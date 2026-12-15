#!/bin/sh
# Experiment (not part of the app): what happens to the router's
# link-layer entry on macOS when a host route for the router points into
# a utun, as the helper adds for a resolver. Run as root on a CI runner.
set -u
say() { echo; echo "=== $* ==="; }
GW=$(netstat -nr -f inet | awk '$1=="default" && $2 !~ /link/ {print $2; exit}')
IF=$(netstat -nr -f inet | awk '$1=="default" && $2 !~ /link/ {print $4; exit}')
MY=$(ipconfig getifaddr "$IF")
echo "gateway $GW interface $IF address $MY"; sw_vers
say "resolv.conf"; grep nameserver /etc/resolv.conf
say "routes before"; netstat -nr -f inet
say "arp before"; arp -an

python3 - <<'PY' &
import socket, time
s = socket.socket(socket.PF_SYSTEM, socket.SOCK_DGRAM, socket.SYSPROTO_CONTROL)
s.connect("com.apple.net.utun_control")
time.sleep(240)
PY
sleep 2
TUN=$(ifconfig -l | tr ' ' '\n' | grep utun | tail -1)
ifconfig "$TUN" inet 198.18.0.1/32 198.18.0.1 alias; ifconfig "$TUN" up
echo "utun: $TUN"

# Watchdog: whatever happens, the experiment's routes go after a while,
# so the runner gets its network back.
clean() {
  route -n delete -inet -host "$GW" -interface "$TUN" >/dev/null 2>&1
  route -n delete -inet -host "$GW" >/dev/null 2>&1
  route -n delete -inet -net "$NET" -ifscope "$IF" >/dev/null 2>&1
}
NET=$(netstat -nr -f inet | awk -v i="$IF" '$2 ~ /^link#/ && $4==i && $1 ~ /\// {print $1; exit}')
echo "subnet route: $NET"

look() {
  echo "-- $1"
  echo "route get scoped:"; route -n get -ifscope "$IF" "$GW" 2>&1 | egrep "gateway|interface|flags|route to|not in table" | sed 's/^/   /'
  echo "arp:"; arp -n "$GW" 2>&1 | sed 's/^/   /'
  echo "table:"; netstat -nr -f inet | awk -v g="$GW" '$1==g || $1=="default"' | sed 's/^/   /'
  # A connection bound to the real interface, as the helper's are.
  printf "bound connection to the internet: "; curl -s -o /dev/null -m 5 --interface "$IF" -w "%{http_code} %{time_total}s\n" http://1.1.1.1/ 2>&1 || echo "FAILED ($?)"
  printf "bound ping of the router: "; ping -c 1 -t 2 -b "$IF" "$GW" >/dev/null 2>&1 && echo ok || echo "no answer"
}

look "0: untouched"

say "1: scoped default + host route of the router into the utun (router has a link-layer entry)"
route -n add -inet default "$GW" -ifscope "$IF"
route -n add -inet -host "$GW" -interface "$TUN"
look "after adding"

say "2: the router's link-layer entry goes away (as after its expiry or a link flap)"
( sleep 25; clean ) &
arp -d "$GW" ifscope "$IF" 2>&1 || arp -d "$GW" 2>&1
look "right after arp -d"
sleep 3
look "3 s later"
sleep 5
look "8 s later"

say "3: fix candidate: a scoped subnet route on the real interface"
route -n add -inet -net "$NET" -interface "$IF" -ifscope "$IF" -cloning 2>&1
look "after scoped subnet route"
sleep 3
look "3 s later"
netstat -nr -f inet | grep -i "$IF" | head -20

say "4: watchdog removes the experiment's routes"
sleep 16
look "after cleanup"
say "routes after"; netstat -nr -f inet | head -30
