#!/bin/sh
set -eu
archive=$1
installer=$(dirname "$0")/install.sh
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
prefix="$tmp/with space"
checksum=$(sha256sum < "$archive" | cut -d' ' -f1)
run() { sh "$installer" --prefix "$prefix" "$@"; }
if run --archive "$archive" --sha256 "$(printf '%064d' 0)"; then exit 1; fi
[ ! -e "$prefix/bin/opcplusplus" ]
run --archive "$archive" --sha256 "$checksum"
run --archive "$archive" --sha256 "$checksum"
"$prefix/bin/opcplusplus" -version
cp -R "$prefix/lib/opcplusplus/current/examples/starter" "$tmp/project"
(cd "$tmp/project" && "$prefix/bin/opcplusplus" -doh Project.doh -ohd Oh -d . -gd Generated -globmode -sourcemap -printxml)
test -s "$tmp/project/Generated/Oh/Actor.oh.map.json"
# Simulate an older installed tree and switch in both directions.
base=$prefix/lib/opcplusplus
current=$(readlink "$base/current")
cp -R "$base/$current" "$base/0.0.1"
ln -s 0.0.1 "$base/previous"
run --rollback
test "$(readlink "$base/current")" = 0.0.1
run --rollback
test "$(readlink "$base/current")" = "$current"
run --uninstall
test ! -L "$prefix/bin/opcplusplus"
test -f "$tmp/project/main.cpp"
printf 'unrelated\n' > "$prefix/bin/opcplusplus"
if run --archive "$archive" --sha256 "$checksum"; then exit 1; fi
grep -qx unrelated "$prefix/bin/opcplusplus"
echo "Installer checks passed"
