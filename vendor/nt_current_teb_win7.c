/*
 * NtCurrentTeb for the Windows 7 build (x86_64 only).
 *
 * With -D win7, Crystal's standard library finds a thread's stack through
 * NtCurrentTeb (src/crystal/system/win32/thread.cr, stack_address), because
 * GetCurrentThreadStackLimits needs Windows 8. Crystal declares NtCurrentTeb
 * as a function to link against, but MinGW-w64 only has it as an inline
 * function in winnt.h, in no library, so the link fails with "undefined
 * reference to `NtCurrentTeb'". This file supplies it.
 *
 * It does what MinGW-w64's winnt.h does on x86_64: GS points to the thread's
 * TEB, whose first member is NT_TIB, and NT_TIB.Self, at offset 0x30, holds
 * the TEB's own address. windows.h is not included, so this definition does
 * not clash with the inline one.
 *
 * Built into vendor/lib/nt_current_teb_win7.o by make/windows.mk and linked
 * into both programs only when WIN7=1.
 */

void *NtCurrentTeb(void) {
  void *teb;
  __asm__("movq %%gs:0x30, %0" : "=r"(teb));
  return teb;
}
