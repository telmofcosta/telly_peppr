# AY-3-8912 Programmable Sound Generator emulation.
#
# The AY chip provides three square-wave tone channels (A, B, C), a noise
# generator, and an envelope generator. It is clocked at half the CPU clock
# (1.7734 MHz on the 128K Spectrum) and accessed via two I/O ports:
#   - 0xFFFD: register select (write) / register read
#   - 0xBFFD: register data write
#
# Registers (R0-R13):
#   R0-R1:  Channel A tone period (12-bit, low/high)
#   R2-R3:  Channel B tone period (12-bit)
#   R4-R5:  Channel C tone period (12-bit)
#   R6:     Noise period (5-bit)
#   R7:     Mixer enable (active low): bits 0-2 = tone A/B/C, bits 3-5 = noise A/B/C
#   R8-R10: Channel A/B/C amplitude (4-bit) or envelope mode (bit 4)
#   R11-R12: Envelope period (16-bit, low/high)
#   R13:    Envelope shape (4-bit)
#
# Tone counters decrement at CLOCK_HZ / 8. When a counter reaches 0, the
# output toggles and the counter reloads from the period register; that
# gives the canonical AY datasheet formula `f_tone = CLOCK_HZ/(16*TP)`
# (the /8 prescaler plus the toggle-on-underflow yielding /16 per cycle).
#
# Noise and envelope counters run at half that rate - CLOCK_HZ / 16 -
# matching the AY-3-8910 datasheet formulas `f_noise = CLOCK_HZ/(16*NP)`
# and `f_env_cycle = CLOCK_HZ/(256*EP)` (16 steps × 16 prescaler).
#
# Audio output is synthesized sample-by-sample during generate(). Register
# writes from the CPU are recorded as timestamped transitions and applied at
# the correct sample position for cycle-accurate sound.
class Spectrum::Audio::AY
  # AY input clock for the 128K Spectrum. The chip is clocked at half
  # the 128K CPU rate (3.5469 MHz / 2), independent of CPU emulation
  # speed and of the 48K's 3.5 MHz crystal - only 128K models have an AY.
  CLOCK_HZ = 1_773_400

  # This chip's input clock in Hz. The emulator only builds 128K-class machines, which use
  # CLOCK_HZ; other platforms clock the chip differently (Atari ST 2 MHz, CPC 1 MHz, MSX about
  # 1.79 MHz), and a music player passes the clock stored in the file.
  getter clock_hz : Int32

  # The channels that reach the output: bit 0 is A, bit 1 is B, bit 2 is C. A music player can
  # mute channels; the emulator never does.
  property channel_mask : UInt8 = 0b111_u8

  def initialize(@clock_hz : Int32 = CLOCK_HZ)
  end

  # Number of addressable registers (14 real + 2 I/O port registers).
  NUM_REGISTERS = 16

  # Logarithmic DAC volume table from real AY-3-8912 measurements.
  # Level 0 = silence, level 15 = maximum. Each step is approximately
  # sqrt(2) (≈1.414x). Values normalized to 0.0-1.0 range.
  DAC_TABLE = StaticArray[
    0.0000_f32, 0.0137_f32, 0.0205_f32, 0.0291_f32,
    0.0423_f32, 0.0618_f32, 0.0847_f32, 0.1369_f32,
    0.1691_f32, 0.2647_f32, 0.3527_f32, 0.4499_f32,
    0.5765_f32, 0.7049_f32, 0.8815_f32, 1.0000_f32,
  ]

  # Per-channel master volume. Three channels at full volume produce
  # ≈0.45 peak, leaving headroom when mixed with beeper (0.3).
  CHANNEL_VOLUME = 0.15_f32

  # --- Register file ---

  # The 16 AY registers. R14-R15 are I/O ports (unused on the Spectrum).
  @registers = StaticArray(UInt8, 16).new(0_u8)

  # Currently selected register (set by port 0xFFFD write).
  @selected_register : UInt8 = 0_u8

  # Direct access for snapshot save. r is 0..15.
  def register_value(r : Int32) : UInt8
    @registers[r & 0x0F]
  end

  def selected_register : UInt8
    @selected_register
  end

  # --- Tone generators (one per channel A/B/C) ---

  # Countdown counters. Decrement each period tick; reload and toggle on zero.
  @tone_counters = StaticArray(Int32, 3).new(0)

  # Current output level for each channel (0 or 1).
  @tone_outputs = StaticArray(Int32, 3).new(0)

  # --- Noise generator ---

  # Noise period countdown counter.
  @noise_counter : Int32 = 0

  # 17-bit linear feedback shift register. Must be nonzero (initialized to 1).
  # Feedback taps at bits 0 and 3 (XOR). Bit 0 is the noise output.
  @noise_lfsr : UInt32 = 1_u32

  # Current noise output (bit 0 of LFSR after last clock).
  @noise_output : Int32 = 0

  # --- Envelope generator ---

  # Envelope period countdown counter.
  @envelope_counter : Int32 = 0

  # Current position within the 16-step amplitude ramp (0-15).
  @envelope_step : Int32 = 0

  # Current envelope amplitude output (0-15).
  @envelope_amplitude : Int32 = 0

  # Whether the envelope has entered its hold phase (stops advancing).
  @envelope_holding : Bool = false

  # Attack direction: 0 = counting down (15→0), 15 = counting up (0→15).
  # XOR with envelope_step gives the amplitude.
  @envelope_attack : Int32 = 0

  # Whether the direction alternates on each cycle (triangle shapes).
  @envelope_alternate : Bool = false

  # Whether the envelope holds after the first cycle.
  @envelope_hold : Bool = false

  # Whether the continue bit is set (envelope repeats vs single-shot).
  @envelope_continue : Bool = false

  # --- Transition recording ---

  # Timestamped register writes recorded during CPU execution. Each entry: {absolute_tstates,
  # register_number, value}. Cleared at the start of each frame by begin_frame.
  @register_transitions = Array({Int64, UInt8, UInt8}).new

  # --- Fractional oscillator stepping ---

  # Tracks sub-tick position for accurate period-tick stepping across samples.
  # Persists across frames to prevent drift.
  @phase_accumulator : Float64 = 0.0

  # Sub-divider that gates the noise and envelope generators. The base oscillator step runs at
  # AY_clock/8 (matching the tone divider), but noise and envelope advance at AY_clock/16 - every
  # *other* base tick. Toggles on each step_oscillators call.
  @subtick : Int32 = 0

  # Selects an AY register. Called when the CPU writes to port 0xFFFD.
  def select_register(value : UInt8) : Nil
    @selected_register = value & 0x0F
  end

  # Writes to the currently selected register with a timestamp for
  # cycle-accurate synthesis. Called when the CPU writes to port 0xBFFD.
  #
  # The transition is queued for synthesis AND immediately mirrored into
  # the live `@registers` array so that subsequent CPU reads from port
  # 0xFFFD see the just-written value (a self-probe pattern used to
  # branch on AY state). The synthesis loop's `apply_register` later
  # replays the same write at the queued T-state; that replay is
  # idempotent for the register values themselves and resets envelope
  # state to the same point.
  def write_register(tstates : Int64, value : UInt8) : Nil
    @register_transitions << {tstates, @selected_register, value}
    apply_register(@selected_register, value)
  end

  # Reads the currently selected register. Called when the CPU reads
  # port 0xFFFD. Returns 0xFF for registers > 13 (I/O ports unused).
  def read_register : UInt8
    reg = @selected_register
    reg < 14 ? @registers[reg] : 0xFF_u8
  end

  # Prepares for a new frame. Clears the transition list.
  def begin_frame : Nil
    @register_transitions.clear
  end

  # Generates audio samples and adds them to the buffer (additive mixing).
  # Called by AudioMixer during its generate() pass, after beeper+tape.
  #
  # *machine_clock_hz* is the CPU clock of the emulated machine and drives
  # `tstates_per_sample` (used to walk register transitions in real T-state
  # time). On real hardware the AY's own oscillator clock is `clock_hz` and
  # is independent of the CPU - it doesn't scale with the host machine.
  #
  # *speed_scale* is the audio-speed-mode multiplier (1.0 = real time).
  # Only the rate_compress mode passes a value != 1.0; it scales both the
  # CPU clock walk and the AY oscillator clock by the same factor so AY
  # tones and beeper edges shift pitch in lockstep with target speed. The
  # AY datasheet doesn't sanction this - it's a deliberate non-hardware
  # behavior owned by AudioSpeedMode::RateCompress.
  #
  # For each sample, pending register transitions are applied at the correct
  # T-state position, then the oscillators are stepped by the appropriate
  # number of period ticks.
  def generate(buffer : Slice(Float32), count : Int32,
               frame_start_tstates : Int64, sample_rate : Int32,
               machine_clock_hz : Int32 = Spectrum::ULA::ULA48K::CLOCK_HZ,
               speed_scale : Float64 = 1.0,
               channel_taps : Array(Slice(Float32))? = nil) : Nil
    return if count <= 0

    tstates_per_sample = machine_clock_hz.to_f64 * speed_scale / sample_rate
    # /8 prescaler matches the tone divider; the /16 noise/envelope
    # divider is realized inside step_oscillators by gating on @subtick.
    ticks_per_sample = @clock_hz.to_f64 * speed_scale / (8.0 * sample_rate)

    sample_t = frame_start_tstates.to_f64
    t_idx = 0

    count.times do |i|
      # Apply all register transitions up to this sample's T-state position.
      while t_idx < @register_transitions.size &&
            @register_transitions[t_idx][0].to_f64 <= sample_t
        apply_register(@register_transitions[t_idx][1], @register_transitions[t_idx][2])
        t_idx += 1
      end

      # Step oscillators by the appropriate number of period ticks, and box-average the output
      # across the sub-ticks within this sample. The AY's tone counters can toggle at up to ~55 kHz
      # - well above Nyquist for a 44.1 kHz sink - so taking only the final state per sample folds
      # those high frequencies back as buzzy aliasing. Averaging across the ~2.5 sub-ticks per
      # sample applies a sinc-shaped low-pass with first null near 17 kHz, which kills the worst
      # aliasing without an explicit filter stage.
      @phase_accumulator += ticks_per_sample
      whole_ticks = @phase_accumulator.to_i
      @phase_accumulator -= whole_ticks

      if whole_ticks > 0
        accum = 0.0_f32
        levels = StaticArray(Float32, 3).new(0.0_f32)
        whole_ticks.times do
          step_oscillators
          accum += current_output
          3.times { |channel| levels[channel] += channel_output(channel) } if channel_taps
        end
        sample = accum / whole_ticks
        channel_taps.try { |taps| 3.times { |channel| taps[channel][i] = levels[channel] / whole_ticks } }
      else
        sample = current_output
        channel_taps.try { |taps| 3.times { |channel| taps[channel][i] = channel_output(channel) } }
      end

      buffer[i] += sample
      sample_t += tstates_per_sample
    end

    # Apply any remaining transitions (for register state consistency).
    while t_idx < @register_transitions.size
      apply_register(@register_transitions[t_idx][1], @register_transitions[t_idx][2])
      t_idx += 1
    end
  end

  # Computes the mixed analog level for the current oscillator state. Each channel passes if both
  # its tone and noise gates are open (real AY mixer is AND of tone and noise per channel; gates can
  # be forced open by the disable bits in R7).
  @[AlwaysInline]
  private def current_output : Float32
    sample = 0.0_f32
    3.times do |channel|
      sample += channel_output(channel) if (@channel_mask >> channel) & 1 != 0
    end
    sample
  end

  # The level of one channel, whatever the channel mask says.
  @[AlwaysInline]
  private def channel_output(channel : Int32) : Float32
    mixer = @registers[7]
    tone_disabled = (mixer >> channel) & 1
    noise_disabled = (mixer >> (channel + 3)) & 1

    tone_out = @tone_outputs[channel] | tone_disabled
    noise_out = @noise_output | noise_disabled
    return 0.0_f32 if (tone_out & noise_out) == 0

    amp_reg = @registers[8 + channel]
    amplitude = (amp_reg & 0x10) != 0 ? @envelope_amplitude : (amp_reg & 0x0F).to_i32
    DAC_TABLE[amplitude] * CHANNEL_VOLUME
  end

  # Steps all oscillators by one base period tick. The base tick is 8 AY clock cycles - every base
  # tick advances the tone counters, while noise and envelope advance every *other* base tick (=16
  # AY cycles), gated by @subtick.
  @[AlwaysInline]
  private def step_oscillators : Nil # ameba:disable Metrics/CyclomaticComplexity
    # Tone generators - every base tick (AY_clock/8).
    3.times do |channel|
      @tone_counters[channel] -= 1
      if @tone_counters[channel] <= 0
        @tone_counters[channel] = tone_period(channel)
        @tone_outputs[channel] ^= 1
      end
    end

    # Noise and envelope tick at half the base rate (AY_clock/16).
    @subtick ^= 1
    return if @subtick != 0

    # Noise generator.
    @noise_counter -= 1
    if @noise_counter <= 0
      period = @registers[6].to_i32 & 0x1F
      @noise_counter = period < 1 ? 1 : period
      # 17-bit LFSR with feedback taps at bits 0 and 3.
      bit0 = @noise_lfsr & 1
      bit3 = (@noise_lfsr >> 3) & 1
      @noise_lfsr >>= 1
      @noise_lfsr |= ((bit0 ^ bit3) << 16)
      @noise_output = (@noise_lfsr & 1).to_i32
    end

    # Envelope generator.
    @envelope_counter -= 1
    if @envelope_counter <= 0
      env_period = (@registers[12].to_i32 << 8) | @registers[11].to_i32
      @envelope_counter = env_period < 1 ? 1 : env_period

      if !@envelope_holding
        @envelope_step += 1
        if @envelope_step >= 16
          @envelope_step = 0
          if !@envelope_continue
            # Shapes 0x00-0x07 (no continue): always hold at 0 after the
            # first cycle, regardless of attack direction.
            @envelope_holding = true
            @envelope_amplitude = 0
          elsif @envelope_hold
            # Continue+Hold: hold at the end-of-cycle amplitude (= 15 ^ attack). With Alternate,
            # invert the direction first so the hold value is the end of the *would-be-next* cycle,
            # which gives shapes 0x0B/0x0F their characteristic flipped hold.
            @envelope_holding = true
            @envelope_attack ^= 0x0F if @envelope_alternate
            @envelope_amplitude = @envelope_attack ^ 0x0F
          elsif @envelope_alternate
            # Alternate without Hold: reverse direction each cycle (continuous triangle).
            @envelope_attack ^= 0x0F
          end
        end
        if !@envelope_holding
          @envelope_amplitude = @envelope_attack ^ @envelope_step
        end
      end
    end
  end

  # Returns the tone period for a channel (0=A, 1=B, 2=C). Period 0 is treated as period 1.
  @[AlwaysInline]
  private def tone_period(channel : Int32) : Int32
    reg = channel * 2
    period = ((@registers[reg + 1].to_i32 & 0x0F) << 8) | @registers[reg].to_i32
    period < 1 ? 1 : period
  end

  # Applies a register write immediately to the internal state.
  # Called during generate() when a transition's T-state is reached.
  private def apply_register(reg : UInt8, value : UInt8) : Nil # ameba:disable Metrics/CyclomaticComplexity
    case reg
    when 0  then @registers[0] = value         # Channel A tone period low
    when 1  then @registers[1] = value & 0x0F  # Channel A tone period high
    when 2  then @registers[2] = value         # Channel B tone period low
    when 3  then @registers[3] = value & 0x0F  # Channel B tone period high
    when 4  then @registers[4] = value         # Channel C tone period low
    when 5  then @registers[5] = value & 0x0F  # Channel C tone period high
    when 6  then @registers[6] = value & 0x1F  # Noise period
    when 7  then @registers[7] = value         # Mixer enable
    when 8  then @registers[8] = value & 0x1F  # Channel A amplitude
    when 9  then @registers[9] = value & 0x1F  # Channel B amplitude
    when 10 then @registers[10] = value & 0x1F # Channel C amplitude
    when 11 then @registers[11] = value        # Envelope period low
    when 12 then @registers[12] = value        # Envelope period high
    when 13
      # Writing the shape register restarts the envelope.
      @registers[13] = value & 0x0F
      @envelope_step = 0
      @envelope_holding = false
      @envelope_counter = ((@registers[12].to_i32 << 8) | @registers[11].to_i32)
      @envelope_counter = 1 if @envelope_counter < 1

      # Decode shape bits: Continue (3), Attack (2), Alternate (1), Hold (0).
      shape = value & 0x0F
      @envelope_continue = (shape & 0x08) != 0
      @envelope_attack = (shape & 0x04) != 0 ? 0 : 0x0F
      @envelope_alternate = (shape & 0x02) != 0
      @envelope_hold = (shape & 0x01) != 0

      # Set initial envelope amplitude.
      @envelope_amplitude = @envelope_attack ^ @envelope_step
    when 14, 15
      @registers[reg] = value # I/O ports (unused on Spectrum)
    end
  end
end
