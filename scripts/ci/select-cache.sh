#!/usr/bin/env bash
set -euo pipefail
case "$1:$2" in
    true:true) echo fresh ;;
    true:false) echo write ;;
    false:true) echo fresh-local ;;
    false:false) echo read ;;
    *) exit 2 ;;
esac
