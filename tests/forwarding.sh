#!/bin/sh
set -eu

rules=$(dirname "$0")/forwarding.nft
router=languard-router-$$
client=languard-client-$$
other=languard-other-$$
wan=languard-wan-$$
cleanup() {
	for ns in "$client" "$other" "$wan" "$router"; do
		ip netns del "$ns" 2>/dev/null || true
	done
}
trap cleanup EXIT
for ns in "$router" "$client" "$other" "$wan"; do
	ip netns add "$ns"
done

r() { ip netns exec "$router" "$@"; }
c() { ip netns exec "$client" "$@"; }
o() { ip netns exec "$other" "$@"; }

link() {
	router_dev=$1
	peer_ns=$2
	network=$3
	ip -n "$router" link add "$router_dev" type veth peer name eth0 netns "$peer_ns"
	ip -n "$peer_ns" link set eth0 address "$4"
	ip -n "$router" link set "$router_dev" up
	ip -n "$peer_ns" link set eth0 up
	ip -n "$router" addr add "198.18.$network.1/24" dev "$router_dev"
	ip -n "$peer_ns" addr add "198.18.$network.2/24" dev eth0
	ip -n "$router" -6 addr add "2001:db8:$((network + 1))::1/64" dev "$router_dev" nodad
	ip -n "$peer_ns" -6 addr add "2001:db8:$((network + 1))::2/64" dev eth0 nodad
	ip -n "$peer_ns" route add default via "198.18.$network.1"
	ip -n "$peer_ns" -6 route add default via "2001:db8:$((network + 1))::1"
}
link ntl "$client" 0 02:00:00:00:00:02
link nto "$other" 1 02:00:00:00:00:03
link ntw "$wan" 2 02:00:00:00:00:04
r sh -ec 'echo 1 >/proc/sys/net/ipv4/ip_forward; echo 1 >/proc/sys/net/ipv6/conf/all/forwarding'
sleep 2
r nft -f - <<'RULES'
table inet lab_firewall {
	chain forward {
		type filter hook forward priority 0; policy drop;
		ct state established,related accept
		iifname { "ntl", "nto" } oifname "ntw" accept
	}
}
RULES
r nft -c -f "$rules"
r nft -f "$rules"
c ping -qc 1 -W 1 198.18.2.2
c ping -6 -qc 1 -W 1 2001:db8:3::2
for name in upstream downstream_v4 downstream_v6; do
	r nft list counter inet languard_lab "$name" | awk '/packets/ { if ($2 > 0) counted=1 } END { exit !counted }'
done
printf '%s\n' 'PASS IPv4 and IPv6 forward traffic increments device counters'

r nft -f - <<'RULES'
add element inet languard_lab blocked_mac { 02:00:00:00:00:02 }
add element inet languard_lab blocked_v4 { 198.18.0.2 }
add element inet languard_lab blocked_v6 { 2001:db8:1::2 }
RULES
if c ping -qc 1 -W 1 198.18.2.2 || c ping -6 -qc 1 -W 1 2001:db8:3::2; then
	exit 1
fi
c ping -qc 1 -W 1 198.18.0.1
o ping -qc 1 -W 1 198.18.2.2
printf '%s\n' 'PASS blocked WAN, router access and unrestricted client'
