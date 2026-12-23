// Global Clash Verge extension script (profiles/Script.js).
//
// Clash Verge Rev 2.x does not expand `prepend-rules:` in Merge.yaml: it copies
// the key verbatim into the generated config and mihomo ignores it.  The
// reliable place to add rules and DNS tweaks that apply to every subscription
// is this global Script profile, which runs after the rule list is assembled.
//
// NetBird's UDP paths (STUN/TURN/QUIC relay) cannot traverse mihomo's TUN /
// fake-IP stack; keeping the control plane, STUN/TURN/relay endpoints and the
// overlay/underlay prefixes DIRECT and off fake-IP is what keeps P2P/relay
// negotiation working while Clash TUN mode is on.

function main(config, profileName) {
  var groups = {};
  var pg = config["proxy-groups"] || [];
  for (var i = 0; i < pg.length; i++) {
    if (pg[i] && pg[i].name) groups[pg[i].name] = true;
  }

  var candidates = [
    // NetBird control plane (api/signal resolve to both of these UpCloud SIN1 IPs).
    "DOMAIN-SUFFIX,netbird.io,DIRECT",
    "IP-CIDR,213.163.201.31/32,DIRECT,no-resolve",
    "IP-CIDR,213.163.206.27/32,DIRECT,no-resolve",
    // NetBird STUN / TURN / relay endpoints (resolved via real DNS).
    "IP-CIDR,94.237.67.239/32,DIRECT,no-resolve",   // stun.netbird.io
    "IP-CIDR,94.237.66.26/32,DIRECT,no-resolve",    // turn.netbird.io
    "IP-CIDR,158.247.249.39/32,DIRECT,no-resolve",  // relay.netbird.io / streamline-vl-icn-0
    "IP-CIDR,94.237.67.55/32,DIRECT,no-resolve",    // streamline-sg-sin1-0
    "IP-CIDR,94.237.77.18/32,DIRECT,no-resolve",    // streamline-sg-sin1-1
    "IP-CIDR,45.32.10.34/32,DIRECT,no-resolve",     // streamline-vl-nrt-1
    // Overlay / underlay networks and WireGuard/ZeroTier UDP.
    "IP-CIDR,100.112.0.0/16,DIRECT",
    "IP-CIDR,172.30.0.0/16,DIRECT",
    "IP-CIDR6,fd00:1:1::/64,DIRECT",
    "IP-CIDR6,fd00::/48,DIRECT",
    "IP-CIDR6,2408::/16,DIRECT",
    "IP-CIDR6,2409::/16,DIRECT",
    "IP-CIDR6,240e::/16,DIRECT",
    "DST-PORT,51820,DIRECT",
    "DST-PORT,9993,DIRECT",
    // Personal splits that used to live in the (ineffective) Merge prepend-rules.
    "DOMAIN-SUFFIX,z.ai,DIRECT",
    "DOMAIN-SUFFIX,smoot.apple.com,🔰 节点选择",
    "DOMAIN-SUFFIX,apple-relay.apple.com,🔰 节点选择",
    "DOMAIN-SUFFIX,cell.com,DIRECT",
    "DOMAIN-SUFFIX,science.org,DIRECT",
    "DOMAIN-SUFFIX,physiology.org,DIRECT",
    "DOMAIN-SUFFIX,elsevier.com,DIRECT",
    "DOMAIN-SUFFIX,codeberg.org,DIRECT",
    "DOMAIN-SUFFIX,deepseek.com,DIRECT",
    "DOMAIN-SUFFIX,bigmodel.cn,DIRECT"
  ];

  // Skip rules that point at a proxy group absent from this subscription, so
  // the same script works on every machine/profile.
  var prepend = [];
  for (var k = 0; k < candidates.length; k++) {
    var rule = candidates[k];
    var target = rule.split(",")[2];
    if (target === "DIRECT" || target === "REJECT" || groups[target]) {
      prepend.push(rule);
    }
  }

  var rules = config.rules || [];
  var filtered = [];
  for (var r = 0; r < rules.length; r++) {
    if (prepend.indexOf(rules[r]) === -1) filtered.push(rules[r]);
  }
  config.rules = prepend.concat(filtered);

  // Do not hand NetBird domains a fake-IP: its UDP STUN/TURN/relay checks are
  // not mapped back to hostnames by mihomo and end up in the proxy path.
  config.dns = config.dns || {};
  var filter = (config.dns["fake-ip-filter"] || []).slice();
  if (filter.indexOf("+.netbird.io") === -1) filter.push("+.netbird.io");
  config.dns["fake-ip-filter"] = filter;

  return config;
}
