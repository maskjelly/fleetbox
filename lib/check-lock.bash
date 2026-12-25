# Shared by heavy and light: big checks first, one at a time and alone, oldest first.
# When no big check is left, small ones run together, up to 3. For 5 minutes in every 20, big checks let
# small ones that waited over 45 min in, so a steady stream of big checks can't hold them back forever.
# A big check the machine has no room for right now doesn't hold up one that does fit.
#
# heavy holds slot-1 exclusively. light shares it, and also takes one of three light slots and its ticket
# folder, so two small checks never work in the same folder. Tests that use fixed ports or a shared database run one
# at a time; list the folders whose tests are fully isolated in FLEETBOX_ISOLATED_TESTS (a bash regex) to let them overlap. Every check runs in its own systemd scope
# with a hard memory cap and no swap; the locks are held until everything it started is gone. The kernel frees every lock on process exit.
# The line is simply the live heavy and light processes by start time: no state to clean up.

[ -f "$HOME/.config/fleetbox/config" ] && . "$HOME/.config/fleetbox/config"
check_bin=$(dirname "$(readlink -f "$0")")
# Others find us in line by this exact path.
[[ $0 == "$check_bin/$lane" ]] || exec bash "$check_bin/$lane" "$@"

# Start time of a process in clock ticks since boot. A dead or stopped (Ctrl-Z) one is not in line.
check_started_at() {
  local stat
  stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
  stat=${stat##*) }
  set -- $stat
  [[ $1 != [ZXTt] ]] || return 1
  echo "${20}"
}

check_available_gb() { awk '/^MemAvailable:/ {print int($2/1048576)}' /proc/meminfo; }

# What all agents together can still use before their shared limit slows them down.
check_shared_room_gb() {
  local slice=/sys/fs/cgroup/user.slice/user-$UID.slice high current cache
  high=$(cat "$slice/memory.high" 2>/dev/null) || { echo 999; return; }
  [[ $high != max ]] || high=$(<"$slice/memory.max")
  [[ $high != max ]] || { echo 999; return; }
  current=$(<"$slice/memory.current")
  cache=$(awk '$1=="inactive_file" || $1=="slab_reclaimable" {sum+=$2} END {printf "%.0f",sum}' "$slice/memory.stat")
  [[ $high =~ ^[0-9]+$ && $current =~ ^[0-9]+$ && $cache =~ ^[0-9]+$ ]] || { echo 0; return; }
  (( cache <= current )) || cache=$current
  echo $(( (high - current + cache) / 1073741824 ))
}

# A number another waiter was started with, or the default.
check_setting() {
  local value
  value=$({ tr '\0' '\n' <"/proc/$1/environ"; } 2>/dev/null | sed -n "s/^$2=\([0-9]*\)\$/\1/p")
  echo "${value:-$3}"
}

# Succeeds when a waiting check could start with the RAM there is now.
check_fits() {
  local job reserve
  job=$(check_setting "$1" HEAVY_JOB_GB 10)
  reserve=$(check_setting "$1" HEAVY_RESERVE_GB 6)
  (( $(check_available_gb) >= job + reserve && $(check_shared_room_gb) >= job ))
}
check_light_fits() {
  local need
  need=$(check_setting "$1" LIGHT_MIN_FREE_GB 12)
  (( need >= 14 )) || need=14
  (( $(check_available_gb) >= need && $(check_shared_room_gb) >= 4 ))
}

check_window() { (( now % 120000 < 30000 )); }

# Succeeds when nothing that goes before us is in line.
check_my_turn() {
  local pid born now
  now=$(awk '{printf "%d", $1*100}' /proc/uptime)
  if [[ $lane == heavy ]]; then
    while read -r pid; do
      born=$(check_started_at "$pid") || continue
      if (( born < check_born || (born == check_born && pid < $$) )) && check_fits "$pid"; then
        reason='earlier big checks are in line'
        return 1
      fi
    done < <(pgrep -f "^bash $check_bin/heavy ")
    # One shared window for every overdue small check, so many of them can't add up to blocking us.
    check_window || return 0
    while read -r pid; do
      born=$(check_started_at "$pid") || continue
      if (( now - born > 270000 )) && check_light_fits "$pid"; then
        reason='a small check has waited 45 min and goes first'
        return 1
      fi
    done < <(pgrep -f "^bash $check_bin/light ")
    return 0
  fi
  if (( now - check_born > 270000 )) && check_window; then return 0; fi
  while read -r pid; do
    check_started_at "$pid" >/dev/null && check_fits "$pid" || continue
    reason='big checks go first'
    return 1
  done < <(pgrep -f "^bash $check_bin/heavy ")
  return 0
}

# light only: a free light slot, our folder, and room for every running small check to reach its cap.
check_join_batch() {
  local n fd slot_fd='' shared='' running=0 folder need available pressure room
  for n in 1 2 3; do
    exec {fd}>>"$check_dir/light-$n" || exit 1
    if flock -n "$fd"; then
      if [[ -z $slot_fd ]]; then
        slot_fd=$fd light_slot=$n
        continue
      fi
    else
      running=$((running+1))
    fi
    exec {fd}>&-
  done
  [[ -n $slot_fd ]] || { reason='3 small checks are running'; return 1; }
  folder=$(pwd -P)
  [[ $folder != */.worktrees/* ]] || { folder=${folder#*/.worktrees/}; folder=${folder%%/*}; }
  exec {fd}>>"$check_dir/folder-${folder//\//_}" || exit 1
  # The machine keeps 10 GB, plus the full 4 GB cap of every small check including this one.
  need=$(( 10 + 4 * (running + 1) ))
  available=$(check_available_gb)
  # They can all still grow to their caps, so count those in full here too.
  room=$(check_shared_room_gb)
  pressure=$(sed -n 's/^some avg10=\([0-9]*\).*/\1/p' /proc/pressure/cpu)
  if ! flock -n "$fd"; then
    reason='a check is running in this ticket folder'
  elif ! [[ -n ${FLEETBOX_ISOLATED_TESTS:-} && $PWD =~ ${FLEETBOX_ISOLATED_TESTS} ]] && exec {shared}>>"$check_dir/shared" && ! flock -n "$shared"; then
    reason='another test run is using the shared ports and databases'
  elif (( available < need )); then
    reason="$available GiB available, need $need GiB beside $running running"
  elif (( room < 4 * (running + 1) )); then
    reason="$room GiB available in shared user budget, need $((4 * (running + 1))) GiB"
  elif (( running && ${pressure:-100} >= 40 )); then
    reason='the processor is busy'
  elif check_ready; then
    light_fd=$slot_fd folder_fd=$fd backend_fd=${shared:-$fd}
    return 0
  fi
  [[ -z $shared ]] || exec {shared}>&-
  exec {slot_fd}>&- {fd}>&-
  return 1
}

check_try() {
  if [[ $lane == heavy ]]; then
    flock -w 1 "$check_fd" || { reason='another check is running'; return 1; }
    check_ready && return 0
    # Don't hold the slot while waiting for RAM.
    flock -u "$check_fd" || exit 1
    return 1
  fi
  # One small check joins at a time, so two can't count the same room.
  flock -w 1 "$admit_fd" || { reason='another check is starting'; return 1; }
  if ! flock -s -n "$check_fd"; then
    reason='a big check is running'
  elif check_join_batch; then
    flock -u "$admit_fd"
    return 0
  else
    flock -u "$check_fd"
  fi
  flock -u "$admit_fd"
  return 1
}

check_acquire() {
  local start=$SECONDS announced=0 reason='' deadline=$((SECONDS+timeout))
  check_dir=${FLEETBOX_LOCK_DIR:-/tmp/fleetbox-locks}
  check_path=$check_dir/slot-1
  if [[ ${FLEETBOX_CHECK_LOCK:-} == "$check_path" ]]; then
    echo "$lane: already inside a queued check; run the wrappers separately" >&2
    exit 2
  fi
  mkdir -p "$check_dir" || exit 1
  exec {check_fd}>>"$check_path" {admit_fd}>>"$check_dir/admission" || exit 1
  light_fd=$check_fd folder_fd=$check_fd backend_fd=$check_fd light_slot=0
  check_born=$(check_started_at $$) || exit 1
  if [[ $lane == heavy ]] && (( budget + reserve > $(awk '/^MemTotal:/ {print int($2/1048576)}' /proc/meminfo) )); then
    echo "heavy: this machine can never have $((budget + reserve)) GiB free; lower HEAVY_JOB_GB or HEAVY_RESERVE_GB" >&2
    exit 2
  fi
  while :; do
    if (( timeout > 0 && SECONDS >= deadline )); then
      echo "$lane: timed out after ${timeout}s ($reason); command not run" >&2
      exit 75
    fi
    if check_my_turn && check_try; then
      exec {admit_fd}>&-
      export FLEETBOX_CHECK_LOCK=$check_path
      (( !announced )) || echo "$lane: started after $((SECONDS-start))s" >&2
      return 0
    fi
    if (( !announced )); then
      echo "$lane: $reason; waiting in line" >&2
      announced=1
    fi
    sleep 1
  done
}

# End everything still in our scope. Returns only once it is empty, so the locks are never freed too early.
check_empty_scope() {
  local dir=/sys/fs/cgroup/user.slice/user-$UID.slice/user@$UID.service/app.slice/$1 tries=0
  while grep -qx 'populated 1' "$dir/cgroup.events" 2>/dev/null; do
    if (( tries++ == 0 )); then
      timeout 20 systemctl --user stop "$1" 2>/dev/null
    else
      { echo 1 >"$dir/cgroup.kill"; } 2>/dev/null
      (( tries != 10 )) || echo "$lane: waiting for leftover processes of this check to end" >&2
      sleep 1
    fi
  done
  return 0
}

check_stop() {
  local rc=$1 i
  trap '' TERM INT HUP
  # setsid can still be starting. Signal only our own job.
  kill -TERM -- "-$child" 2>/dev/null || kill -TERM "$child" 2>/dev/null || :
  for i in {1..20}; do
    kill -0 -- "-$child" 2>/dev/null || break
    sleep 0.1
  done
  kill -KILL -- "-$child" 2>/dev/null || :
  # Anything that left our process group is still in the scope. We hold the locks until it is gone.
  check_empty_scope "$scope"
  wait "$child" 2>/dev/null || :
  exit "$rc"
}

check_start() {
  cap_gb=4
  if [[ $lane == heavy ]]; then
    # 12 GB, or the budget if larger; never more than the machine had free at the start minus 4, nor the 16 a thread gets.
    cap_gb=$(( budget + reserve - 4 > 12 ? 12 : budget + reserve - 4 ))
    (( cap_gb >= budget )) || cap_gb=$budget
    (( cap_gb <= 16 )) || cap_gb=16
  fi
  # systemd-run needs this to find the user's systemd; some shells lack it.
  export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$UID}
  scope=fleetbox-$lane-$$-$check_born.scope
  # The inner shell holds the locks from inside the scope, so they last as long as the job even if we are killed.
  # It closes them only in the command, so a background daemon can't keep them forever.
  setsid systemd-run --user --scope --quiet --collect --slice=app.slice --unit="$scope" \
    -p MemoryMax="${cap_gb}G" -p MemorySwapMax=0 -p OOMPolicy=kill -- \
    bash -c 'a=$1 b=$2 c=$3 d=$4 outer=$5; shift 5
    "$@" {a}>&- {b}>&- {c}>&- {d}>&-
    rc=$?
    # Normally the wrapper ends what is left. If it is gone, end the whole scope here.
    # Asking for our parent, not whether its pid exists: a killed wrapper can linger as a zombie.
    grep -q "^PPid:[[:space:]]*$outer$" "/proc/$$/status" || echo 1 >"/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)/cgroup.kill"
    exit $rc' check "$check_fd" "$light_fd" "$folder_fd" "$backend_fd" "$$" "$@" <&0 &
  child=$!
  trap 'check_stop 143' TERM
  trap 'check_stop 130' INT
  trap 'check_stop 129' HUP
}

check_finish() {
  wait "$child" 2>/dev/null
  rc=$?
  check_empty_scope "$scope"
  trap - TERM INT HUP
  exec {check_fd}>&-
}
