# Sample outside the timed interval. A quiet start cannot reserve the host.
quiet_start() {
  local attempt idle minimum=75 needed=1 streak=0
  if [[ ${STAGE_ISOLATED:-0} == 1 ]]; then minimum=93; needed=2; fi
  for attempt in {1..90}; do
    idle=$(top -l 2 -n 0 -s 1 | awk '/CPU usage/{v=$7} END{print v+0}')
    print "$1 $2 $3 $idle" >>"$out/idle.txt"
    if (( idle >= minimum )); then streak=$((streak+1)); else streak=0; fi
    if (( streak >= needed )); then return 0; fi
  done
  print -u2 "CPU idle did not hold at $minimum% before $1 $2 $3"
  return 1
}
