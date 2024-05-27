#!/usr/bin/env bash

set -e
set -x

sudo perf record -F 99 -a -g zig-out/bin/termgfx $@
sudo perf script -f > out.perf
/home/joyal/ProgramFiles/FlameGraph/stackcollapse-perf.pl out.perf > out.folded
/home/joyal/ProgramFiles/FlameGraph/flamegraph.pl out.folded > kernel.svg

sudo rm -f out.perf out.folded perf.data.old
firefox kernel.svg
