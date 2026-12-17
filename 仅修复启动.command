#!/bin/sh
launcher_dir="$(CDPATH='' cd "$(dirname "$0")" && pwd)" || exit 1
exec /usr/bin/perl "$launcher_dir/安装补丁.command" --startup-only "$@"
