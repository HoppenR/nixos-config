# Sites. Everything that differs between them lives here; VLAN numbers (net in
# roles/common.nix) are the same everywhere.
{
  "home" = {
    ipBase = "192.168";
    ip6Base = "fd42:36f4";
    domain = "hoppenr.xyz";
    timeZone = "Europe/Stockholm";
    # hostapd's regulatory domain; the default for port-forwarded HTTPS (endpoints)
    countryCode = "SE";
    # SSIDs; mgmt and guest get _24/_5 per radio
    wifi = {
      mgmt = "asgard";
      guest = "midgard";
      iot = "helheim";
    };
  };
}
