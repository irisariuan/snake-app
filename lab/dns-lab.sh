#!/bin/sh
# LAB (temporary): which DNS setting makes the system resolver send its
# queries into a utun that takes the default routes, on macOS.
set -u
PY=/usr/bin/python3
IF=$(netstat -nr -f inet | awk '$1=="default" {print $NF; exit}')
GW=$(netstat -nr -f inet | awk '$1=="default" {print $2; exit}')
RES=$(awk '$1=="nameserver"{print $2; exit}' /etc/resolv.conf)
SVC=$(networksetup -listnetworkserviceorder | grep -B1 "Device: $IF)" | head -1 | sed 's/^([0-9]*) //')
sw_vers | tr '\n' ' '; echo; echo "interface $IF gateway $GW resolver $RES service '$SVC'"
cat > /tmp/utun.py <<'P'
import socket, struct, fcntl, sys, time, os
s = socket.socket(32, socket.SOCK_DGRAM, 2)          # PF_SYSTEM, SYSPROTO_CONTROL
info = struct.pack("I96s", 0, b"com.apple.net.utun_control")
info = fcntl.ioctl(s, 0xC0644E03, info)              # CTLIOCGINFO
s.connect((struct.unpack("I96s", info)[0], 0))
name = s.getsockopt(2, 2, 16).rstrip(b"\0").decode()  # UTUN_OPT_IFNAME
print(name, flush=True)
while True:
    try: s.recv(4096)
    except Exception: time.sleep(0.1)
P
$PY /tmp/utun.py > /tmp/utun.name &
UPID=$!
sleep 1; UT=$(cat /tmp/utun.name); echo "lab interface $UT"
cleanup() {
  networksetup -setdnsservers "$SVC" Empty 2>/dev/null
  printf 'remove State:/Network/Service/snake-lab/DNS\nremove State:/Network/Service/snake-lab/IPv4\n' | scutil
  route -q -n delete -inet 0.0.0.0/1; route -q -n delete -inet 128.0.0.0/1
  route -q -n delete -inet "$RES" 2>/dev/null; route -q -n delete -inet 198.18.0.2 2>/dev/null
  route -q -n delete -inet -net "$RES/32" -ifscope "$IF" 2>/dev/null
  kill $UPID 2>/dev/null
}
( sleep 150; cleanup ) > /dev/null 2>&1 &
DOG=$!
ifconfig "$UT" inet 198.18.0.1/30 198.18.0.1 alias; ifconfig "$UT" up
route -q -n add -inet default "$GW" -ifscope "$IF" 2>&1 | head -1
route -q -n add -inet 0.0.0.0/1 -interface "$UT"; route -q -n add -inet 128.0.0.0/1 -interface "$UT"
route -q -n add -inet 198.18.0.2 -interface "$UT"
N=0
ask() { # label
  N=$((N+1)); NAME="lab$N-$$.example.com"
  dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null; sleep 1
  tcpdump -i "$IF" -n -l "udp port 53" > /tmp/real.txt 2>/dev/null & T1=$!
  tcpdump -i "$UT" -n -l "udp port 53" > /tmp/utun.txt 2>/dev/null & T2=$!
  sleep 1.5
  ( dscacheutil -q host -a name "$NAME" > /dev/null 2>&1 & Q=$!; sleep 5; kill $Q 2>/dev/null ) 
  kill $T1 $T2 2>/dev/null; sleep 0.3
  echo "[$1] queries for $NAME: on $IF (real) $(grep -c "$NAME" /tmp/real.txt), on $UT (capture) $(grep -c "$NAME" /tmp/utun.txt); sent to: $(cat /tmp/real.txt /tmp/utun.txt | grep "$NAME" | awk '{print $5}' | sort -u | tr '\n' ' ')"
  echo "[$1] first resolver: $(scutil --dns | sed -n '/^resolver #1/,/^$/p' | grep -E 'nameserver|if_index|flags' | tr -s ' ' | tr '\n' ';')"
}
echo "=== A. as the helper does now: route of the network's resolver into the capture"
route -q -n add -inet "$RES" -interface "$UT"
route -q -n add -inet -net "$RES/32" -interface "$IF" -ifscope "$IF" -cloning
ask A
route -q -n delete -inet "$RES"; route -q -n delete -inet -net "$RES/32" -ifscope "$IF"
echo "=== B. networksetup: the service's DNS server set to an address inside the capture (as wg-quick does)"
networksetup -setdnsservers "$SVC" 198.18.0.2; sleep 2
ask B
networksetup -setdnsservers "$SVC" Empty; sleep 2
echo "=== C. scutil: an extra DNS entry in the dynamic store for all names (as vpnc-script does)"
printf 'd.init\nd.add ServerAddresses * 198.18.0.2\nd.add SupplementalMatchDomains * ""\nset State:/Network/Service/snake-lab/DNS\n' | scutil; sleep 2
ask C
scutil --dns | sed -n '1,25p'
printf 'remove State:/Network/Service/snake-lab/DNS\n' | scutil; sleep 1
echo "=== D. scutil: the same with the capture as a service of its own (IPv4 entry too)"
printf 'd.init\nd.add Addresses * 198.18.0.1\nd.add InterfaceName %s\nd.add Router 198.18.0.1\nset State:/Network/Service/snake-lab/IPv4\nd.init\nd.add ServerAddresses * 198.18.0.2\nd.add SupplementalMatchDomains * ""\nset State:/Network/Service/snake-lab/DNS\n' "$UT" | scutil; sleep 2
ask D
scutil --dns | sed -n '1,25p'
echo "=== after cleanup"
kill $DOG 2>/dev/null; cleanup; sleep 2
ask after
netstat -nr -f inet | head -8
