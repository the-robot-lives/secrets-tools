#!/bin/bash
# otp-run: prompt detection, code injection, echo masking (incl. split echoes),
# retry/abort, idle timeout without a tty, exit codes.
# Uses --no-dialog + code commands so no macOS dialog ever appears.
set -u
cd "$(dirname "$0")"
OTP=../bin/otp-run; F=fixtures; fail=0
check() { if eval "$2"; then echo "ok   - $1"; else echo "FAIL - $1"; fail=1; fi; }

out=$(OTP_RUN_CMD='echo 123456' "$OTP" --no-dialog -- $F/fake-npm </dev/null); rc=$?
check "npm prompt answered (exit 0)" '[ $rc -eq 0 ] && grep -q "ok len=6" <<<"$out"'
check "npm code masked in output" '! grep -q 123456 <<<"$out"'

out=$(printf 'Y\n' | OTP_RUN_CMD_HEX='echo 654321' "$OTP" --no-dialog -- $F/fake-hex 2>&1); rc=$?
check "OTP_RUN_CMD_HEX only applies when argv0 is mix" '[ $rc -ne 0 ] && grep -q interrupting <<<"$out"'
out=$(printf 'Y\n' | "$OTP" --no-dialog --otp-cmd 'echo 654321' -- $F/fake-hex); rc=$?
check "hex: other prompts pass through + code answered" '[ $rc -eq 0 ] && grep -q "proceed=Y" <<<"$out" && grep -q published <<<"$out"'
check "hex code masked" '! grep -q 654321 <<<"$out"'

out=$(printf 'Y\n' | OTP_RUN_CMD='echo 111111' "$OTP" --no-dialog -- $F/fake-hex 2>&1); rc=$?
check "rejected code + no terminal -> interrupt, no hang" '[ $rc -ne 0 ] && grep -q interrupting <<<"$out"'

out=$(OTP_RUN_CMD='echo notacode' "$OTP" --no-dialog -- $F/fake-npm </dev/null 2>&1); rc=$?
check "non-numeric code command output rejected" '[ $rc -ne 0 ] && grep -q "no usable code" <<<"$out"'

# ANSI-coloured output from a code command must still validate.
out=$(OTP_RUN_CMD="printf '\\033[32m123456\\033[0m\\t\\n'" "$OTP" --no-dialog -- $F/fake-npm </dev/null 2>&1); rc=$?
check "ansi + whitespace around code command output stripped" '[ $rc -eq 0 ] && grep -q "ok len=6" <<<"$out"'

# Full-width digits must be rejected (CODE_RE is ASCII-only).
out=$(OTP_RUN_CMD="printf '１２３４５６'" "$OTP" --no-dialog -- $F/fake-npm </dev/null 2>&1); rc=$?
check "full-width digits rejected" '[ $rc -ne 0 ] && grep -q "no usable code" <<<"$out"'

# The code echoed by the child in two chunks (split across pty reads) must be
# masked in stdout AND stderr.
out=$(OTP_RUN_CMD='echo 123456' "$OTP" --no-dialog -- $F/fake-npm-split </dev/null 2>&1); rc=$?
check "split echo: answered + masked in stdout and stderr" '[ $rc -eq 0 ] && grep -q "ok len=6" <<<"$out" && ! grep -q 123456 <<<"$out"'

# Without a tty, a silent non-OTP prompt must not hang: --idle-timeout fires.
out=$(OTP_RUN_CMD='echo 123456' "$OTP" --no-dialog --idle-timeout 2 -- $F/fake-hang </dev/null 2>&1); rc=$?
check "idle timeout: silent child interrupted, no hang" '[ $rc -ne 0 ] && grep -q interrupting <<<"$out"'

# Regression (idle clock vs the answer hand-off): answering blocks inside
# answer() for as long as the code command / dialog takes, and the idle clock
# must not count that block as child silence. Old code reset nothing, so the
# instant answer() returned, the idle timer (already expired) fired and killed
# a run that had just been answered.
start=$(date +%s)
out=$(OTP_RUN_CMD='sleep 4; echo 123456' "$OTP" --no-dialog --idle-timeout 2 -- $F/fake-npm </dev/null 2>&1); rc=$?
dur=$(( $(date +%s) - start ))
check "long code hand-off resets the idle clock (no instant idle kill)" '[ $rc -eq 0 ] && grep -q "ok len=6" <<<"$out" && ! grep -q "no output for" <<<"$out" && [ $dur -lt 20 ]'

# No code available at all (no code command, --no-dialog) and no terminal:
# answer() must interrupt at once, well before the idle timeout.
start=$(date +%s)
out=$("$OTP" --no-dialog --idle-timeout 20 -- $F/fake-npm </dev/null 2>&1); rc=$?
dur=$(( $(date +%s) - start ))
check "no code + no tty interrupts at once" '[ $rc -ne 0 ] && [ $dur -lt 10 ] && grep -q "no code and no terminal" <<<"$out"'

# A --prompt regex that matches the empty string is rejected at startup.
"$OTP" --prompt '.*' -- true 2>/dev/null; check "empty-matching --prompt rejected (exit 2)" '[ $? -eq 2 ]'
out=$(OTP_RUN_CMD='echo 123456' "$OTP" --no-dialog --prompt 'Enter OTP:?' -- $F/fake-npm </dev/null 2>&1); rc=$?
check "valid custom --prompt still answers" '[ $rc -eq 0 ] && grep -q "ok len=6" <<<"$out"'

start=$(date +%s)
out=$("$OTP" --no-dialog -- $F/fake-beam </dev/null 2>&1); rc=$?
dur=$(( $(date +%s) - start ))
check "child ignoring ^C is SIGTERMed (no hang, <30s)" '[ $rc -ne 0 ] && [ $dur -lt 30 ] && grep -q SIGTERM <<<"$out"'

"$OTP" -- false; check "exit status passes through" '[ $? -eq 1 ]'
"$OTP" -- no-such-cmd-xyz 2>/dev/null; check "missing command -> 127" '[ $? -eq 127 ]'

# Hex 2.7 retry prompt arrives on the same line as the rejected code: it must
# be detected at once (regression: it went unseen until the idle timeout).
# Retries go to the dialog by design, so with --no-dialog the detected retry
# prompt ends in an immediate interrupt, well before the 20s idle timeout.
start=$(date +%s)
out=$("$OTP" --no-dialog --idle-timeout 20 --otp-cmd 'echo 111111' -- $F/fake-hex-otp </dev/null 2>&1); rc=$?
dur=$(( $(date +%s) - start ))
check "same-line retry prompt detected at once (hex 2.7)" '[ $rc -ne 0 ] && [ $dur -lt 10 ] && grep -q "no code and no terminal" <<<"$out" && ! grep -q "no output for" <<<"$out"'

# npm web auth: the login URL is opened once, and the idle allowance grows to
# WEB_AUTH_WAIT so a silent wait for browser approval isn't interrupted.
olog=$(mktemp)
out=$(OTP_TEST_OPEN_LOG=$olog OTP_RUN_OPENER=$F/fake-open "$OTP" --no-dialog --idle-timeout 1 -- $F/fake-npm-webauth </dev/null 2>&1); rc=$?
check "npm web auth: URL opened once, idle extended, publish completes" '[ $rc -eq 0 ] && grep -q "fake-pkg@1.0.0" <<<"$out" && [ "$(cat $olog)" = "https://www.npmjs.com/auth/cli/0f1e2d3c-aaaa-bbbb-cccc-1234567890ab" ]'
: > "$olog"
out=$(OTP_TEST_OPEN_LOG=$olog OTP_RUN_OPENER=$F/fake-open FAKE_WEBAUTH_WAIT=0 "$OTP" --no-dialog --no-open -- $F/fake-npm-webauth </dev/null 2>&1); rc=$?
check "npm web auth --no-open: URL printed, nothing opened" '[ $rc -eq 0 ] && [ ! -s "$olog" ] && grep -q "browser login needed" <<<"$out"'
rm -f "$olog"

# Dialog script returns the submitted text (regression: reading `result` after
# an `if` raised -2753, so every submitted code was dropped). The dialog call is
# swapped for a literal reply record, so no window opens. macOS only.
if [ "$(uname)" = Darwin ]; then
  dialog_script() {
    python3 - "$OTP" "$1" <<'PY'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("otprun", sys.argv[1])
spec = importlib.util.spec_from_loader("otprun", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
s = m.dialog_script(5, sys.argv[2])
print(s.replace("activate\n", "").replace("beep\n", ""))
PY
  }
  # The real script (dialog call included) must build and compile.
  real=$(python3 - "$OTP" <<'PY2'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("otprun", sys.argv[1])
spec = importlib.util.spec_from_loader("otprun", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
print(m.dialog_script(42))
PY2
)
  check "real dialog script builds + compiles" 'grep -q "giving up after 42" <<<"$real" && osacompile -o /tmp/otp-run-dialog-$$.scpt -e "$real" 2>/dev/null'
  rm -f /tmp/otp-run-dialog-$$.scpt
  out=$(osascript -e "$(dialog_script '{gave up:false, text returned:"111222", button returned:"Submit"}')" t m 2>&1)
  want=$(printf 'Submit\tfalse\t111222')
  check "dialog script returns button, gave-up and text" '[ "$out" = "$want" ]'
  out=$(osascript -e "$(dialog_script '{gave up:true, text returned:"", button returned:""}')" t m 2>&1)
  want=$(printf '\ttrue\t')
  check "dialog script reports give-up" '[ "$out" = "$want" ]'
fi
exit $fail
