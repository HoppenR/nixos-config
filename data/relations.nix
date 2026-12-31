# Relations between roles at one site
{
  # the AdGuard Home web UI, through the client's Caddy
  adguardhome = {
    host = "router";
    clients = [ "logic" ];
  };
  # the router serves the client's sites: DNS records, routes and the port forward to
  # its Caddys
  endpoints = {
    host = "router";
    clients = [ "logic" ];
  };
  # controllers that may reach the IoT devices (Home Assistant, ESPHome)
  iot = {
    host = "router";
    clients = [ "logic" ];
  };
  # the Proxmox web UI, through the client's Caddy
  proxmox = {
    host = "hypervisor";
    clients = [ "logic" ];
  };
  # app data on storage, mounted over SFTP
  rcloneMounts = {
    host = "storage";
    clients = [ "logic" ];
  };
  # the stream server, and its player on the client
  streams = {
    host = "logic";
    clients = [ "workstation" ];
  };
  # syncoid pushes the client's datasets to storage
  zfsReplication = {
    host = "storage";
    clients = [ "logic" ];
  };
  # the client's ZFS event mails, relayed by the host's postfix
  zed = {
    host = "logic";
    clients = [ "storage" ];
  };
}
