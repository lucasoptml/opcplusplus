#!/bin/sh
# Install from a published GitHub release or a locally verified archive.
set -eu
die() { printf '%s\n' "$*" >&2; exit 1; }
prefix=${HOME:?}/.local
version=0.11.0
archive=
digest=
mode=install
while [ "$#" -gt 0 ]; do
    case "$1" in
        --version|--prefix|--archive|--sha256)
            [ "$#" -ge 2 ] || die "Missing value for $1"
            case "$1" in
                --version) version=$2 ;;
                --prefix) prefix=$2 ;;
                --archive) archive=$2 ;;
                --sha256) digest=$2 ;;
            esac
            shift 2 ;;
        --uninstall) mode=uninstall; shift ;;
        --rollback) mode=rollback; shift ;;
        --help) echo "sh install.sh [--version X.Y.Z] [--prefix PATH] [--archive FILE --sha256 HEX] [--rollback | --uninstall]"; exit 0 ;;
        *) die "Unknown argument $1" ;;
    esac
done
[ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] || die "Requires Linux x86-64"
getconf GNU_LIBC_VERSION >/dev/null 2>&1 || die "Requires glibc Linux"
case "$prefix" in /*) ;; *) die "Use an absolute --prefix" ;; esac
case "$version" in *[!0-9.]*|'') die "Invalid version" ;; esac
printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "Expected X.Y.Z"
base=$prefix/lib/opcplusplus
link=$prefix/bin/opcplusplus
exe=bin/linux/Release/opcplusplus
[ ! -L "$base" ] || die "Refusing symlinked install root"
if [ -e "$link" ] || [ -L "$link" ]; then
    [ "$(readlink "$link" || true)" = "$base/current/$exe" ] || die "Refusing to replace $link"
fi
if [ "$mode" = uninstall ]; then
    [ -f "$base/.opcpp-managed" ] || die "No managed installation"
    rm -f -- "$link"
    # Only remove our links and marked version trees.
    for entry in "$base"/[0-9]*; do
        [ -d "$entry" ] && [ ! -L "$entry" ] && [ -f "$entry/.opcpp-installed" ] || continue
        rm -rf -- "$entry"
    done
    rm -f -- "$base/current" "$base/previous" "$base/.opcpp-managed"
    rmdir -- "$base" 2>/dev/null || true
    exit 0
fi
if [ -e "$base" ] && [ ! -f "$base/.opcpp-managed" ]; then
    die "Install root already exists and is unmanaged: $base"
fi
mkdir -p "$base" "$prefix/bin"
touch "$base/.opcpp-managed"
tmp=$(mktemp -d "$base/.install.XXXXXXXX")
incomplete=
cleanup() {
    if [ -n "$incomplete" ]; then rm -rf -- "$incomplete"; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
old=$(readlink "$base/current" || true)
if [ "$mode" = rollback ]; then
    version=$(readlink "$base/previous") || die "No previous installation"
    [ -f "$base/$version/.opcpp-installed" ] || die "Missing previous installation"
else
    name=opcplusplus-$version-linux-x64.tar.gz
    url=https://github.com/lucasoptml/opcplusplus/releases/download/v$version
    if [ -z "$archive" ]; then
        archive=$tmp/$name
        curl -fsSL --proto '=https' --proto-redir '=https' "$url/$name" -o "$archive"
        if [ -z "$digest" ]; then
            curl -fsSL --proto '=https' --proto-redir '=https' "$url/SHA256SUMS" -o "$tmp/sums"
            digest=$(awk -v name="$name" '$2 == name {print $1}' "$tmp/sums")
        fi
    fi
    [ "${#digest}" -eq 64 ] || die "Supply the release SHA-256 with --sha256"
    actual=$(sha256sum < "$archive" | cut -d' ' -f1)
    [ "$digest" = "$actual" ] || die "Archive checksum mismatch"
    if [ -e "$base/$version" ]; then
        [ "$(cat "$base/$version/.opcpp-installed" 2>/dev/null)" = "$actual" ] || die "Version directory already exists with different contents"
    else
        # Windows-backed WSL directories can stay locked after executing a binary.
        # Stage at the final path, then atomically switch just the current link.
        sdk=$base/$version
        mkdir "$sdk"
        incomplete=$sdk
        tar -xzf "$archive" --no-same-owner --strip-components=1 -C "$sdk" opcplusplus
        "$sdk/$exe" -version | grep -Fx "opC++ Compiler v. $version" || die "Compiler version mismatch"
        (cd "$sdk/examples/starter" && "$sdk/$exe" -silent -force -doh Project.doh -ohd Oh -d . -gd "$tmp/check" -globmode)
        [ -f "$tmp/check/Generated.oohindex" ] || die "Generation failed"
        printf '%s\n' "$actual" > "$sdk/.opcpp-installed"
        incomplete=
    fi
fi
if [ -n "$old" ] && [ "$old" != "$version" ]; then
    ln -s "$old" "$tmp/previous"
    mv -Tf "$tmp/previous" "$base/previous"
fi
ln -s "$version" "$tmp/current"
mv -Tf "$tmp/current" "$base/current"
if [ ! -L "$link" ]; then ln -s "$base/current/$exe" "$link"; fi
printf 'Installed opC++ %s. Add %s/bin to PATH.\n' "$version" "$prefix"
