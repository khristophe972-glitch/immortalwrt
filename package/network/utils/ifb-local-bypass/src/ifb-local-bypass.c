// SPDX-License-Identifier: GPL-2.0
/* Skip the ifb detour for the traffic that terminates on a socket of the
 * router itself.
 *
 * eth1 sits behind the Freebox's NAT: every descending packet carries the
 * router's WAN address as its destination, the router's own downloads as
 * well as the flows that a DNAT rule sends on to a LAN host. The address
 * therefore tells nothing apart, and bpf_fib_lookup() answers "local" for
 * all of them. The socket table is what knows: only a flow the router
 * opened itself has a connected socket, and this runs before PREROUTING,
 * so no DNAT'd flow can match one -- provided an unconnected UDP socket,
 * which matches any tuple, is not counted as connected (see
 * local_socket()).
 *
 * TC_ACT_OK leaves the ingress chain, so the mirred after this filter does
 * not run and the packet goes up the stack untouched; TC_ACT_UNSPEC falls
 * through to it. Everything the program does not understand (non-initial
 * fragments, extension headers, non-IP) keeps the old path.
 */

#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <linux/in.h>
#include <linux/ip.h>
#include <linux/ipv6.h>
#include <linux/pkt_cls.h>
#include <linux/tcp.h>
#include <bpf/bpf_endian.h>
#include <bpf/bpf_helpers.h>

char _license[] SEC("license") = "GPL";

/* include/net/ip.h; repeated here so the file does not depend on whether
 * the header tree of the build reaches it. */
#ifndef IP_OFFSET
#define IP_OFFSET	0x1fff
#endif

/* TCP and UDP headers both start with two 16-bit ports; the rest of the
 * word is not read. */
struct l4_ports {
	__be16 source;
	__be16 dest;
	__be16 len;
	__be16 csum;
};

static __always_inline int local_socket(struct __sk_buff *skb,
					struct bpf_sock_tuple *tuple,
					__u32 len, __u8 proto)
{
	struct bpf_sock *sk;
	int local;

	if (proto == IPPROTO_TCP)
		sk = bpf_sk_lookup_tcp(skb, tuple, len, BPF_F_CURRENT_NETNS, 0);
	else
		sk = bpf_sk_lookup_udp(skb, tuple, len, BPF_F_CURRENT_NETNS, 0);
	if (!sk)
		return 0;

	/* TCP: a listener is not this packet's socket. What marks a flow of
	 * the router is a connection that already exists; a SYN and its
	 * request socket map back to the listener and keep the old path.
	 *
	 * UDP: a socket bound to a wildcard address stays in state
	 * TCP_CLOSE and matches any tuple, a DNAT'd flow on the same port
	 * included, so only a connected one -- TCP_ESTABLISHED, set by
	 * connect() -- is taken as the router's own.
	 */
	if (proto == IPPROTO_TCP)
		local = sk->state != BPF_TCP_LISTEN;
	else
		local = sk->state == BPF_TCP_ESTABLISHED;
	bpf_sk_release(sk);
	return local;
}

SEC("tc")
int ifb_local_bypass(struct __sk_buff *skb)
{
	struct bpf_sock_tuple tuple = {};

	if (skb->protocol == bpf_htons(ETH_P_IP)) {
		struct iphdr iph;
		struct l4_ports ports;
		__u32 off;

		if (bpf_skb_load_bytes(skb, ETH_HLEN, &iph, sizeof(iph)))
			return TC_ACT_UNSPEC;
		/* A non-initial fragment carries no ports. */
		if (iph.frag_off & bpf_htons(IP_OFFSET))
			return TC_ACT_UNSPEC;
		if (iph.protocol != IPPROTO_TCP && iph.protocol != IPPROTO_UDP)
			return TC_ACT_UNSPEC;
		/* Below 5 the header is malformed; do not read past it. */
		if ((iph.ihl & 0xf) < 5)
			return TC_ACT_UNSPEC;

		off = ETH_HLEN + (iph.ihl & 0xf) * 4;
		if (bpf_skb_load_bytes(skb, off, &ports, sizeof(ports)))
			return TC_ACT_UNSPEC;

		tuple.ipv4.saddr = iph.saddr;
		tuple.ipv4.daddr = iph.daddr;
		tuple.ipv4.sport = ports.source;
		tuple.ipv4.dport = ports.dest;

		if (local_socket(skb, &tuple, sizeof(tuple.ipv4), iph.protocol))
			return TC_ACT_OK;
		return TC_ACT_UNSPEC;
	}

	if (skb->protocol == bpf_htons(ETH_P_IPV6)) {
		struct ipv6hdr ip6h;
		struct l4_ports ports;
		__u32 off = ETH_HLEN + sizeof(ip6h);

		if (bpf_skb_load_bytes(skb, ETH_HLEN, &ip6h, sizeof(ip6h)))
			return TC_ACT_UNSPEC;
		/* Extension headers would move the ports: keep the old path. */
		if (ip6h.nexthdr != IPPROTO_TCP && ip6h.nexthdr != IPPROTO_UDP)
			return TC_ACT_UNSPEC;
		if (bpf_skb_load_bytes(skb, off, &ports, sizeof(ports)))
			return TC_ACT_UNSPEC;

		__builtin_memcpy(tuple.ipv6.saddr, &ip6h.saddr, 16);
		__builtin_memcpy(tuple.ipv6.daddr, &ip6h.daddr, 16);
		tuple.ipv6.sport = ports.source;
		tuple.ipv6.dport = ports.dest;

		if (local_socket(skb, &tuple, sizeof(tuple.ipv6), ip6h.nexthdr))
			return TC_ACT_OK;
	}

	return TC_ACT_UNSPEC;
}
