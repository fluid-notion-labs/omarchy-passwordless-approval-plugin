#!/bin/bash
# Start N overlapping `pkexec true` in the background (default 4); log to ~/pkexec.log; returns at once.
N=${1:-4}
for i in $(seq 1 $N); do
  setsid bash -c 'i=$1; echo "$(date +%T.%N) #$i start" >> ~/pkexec.log; pkexec true 2>>~/pkexec.log; rc=$?; echo "$(date +%T.%N) #$i exit=$rc" >> ~/pkexec.log' _ $i </dev/null >/dev/null 2>&1 &
  sleep 0.3
done
