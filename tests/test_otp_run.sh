#!/usr/bin/env bash
# otp-run: prompt detection, code injection, echo masking, retry/abort, exit codes.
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

"$OTP" -- false; check "exit status passes through" '[ $? -eq 1 ]'
"$OTP" -- no-such-cmd-xyz 2>/dev/null; check "missing command -> 127" '[ $? -eq 127 ]'
exit $fail
