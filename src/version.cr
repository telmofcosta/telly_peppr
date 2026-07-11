# Compile-time version string. Resolved from version.txt via tools/version.sh
# (see that script). The macro backtick runs at build time with CWD = repo
# root; a malformed or missing version.txt fails the compilation.
module TellyPeppr
  VERSION = {{ `sh tools/version.sh`.chomp.stringify }}
end
