variable "region" {
  description = "AWS region for the VPN server. Its location is where your traffic will appear to come from."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Name prefix for the AWS resources."
  type        = string
  default     = "wg-vpn"
}

variable "instance_type" {
  description = "EC2 instance type. Graviton (t4g) and x86 types both work; the AMI architecture follows it."
  type        = string
  default     = "t4g.nano"
}

variable "wireguard_port" {
  description = "UDP port WireGuard listens on."
  type        = number
  default     = 51820
}

variable "tunnel_cidr" {
  description = "Private subnet used inside the tunnel. The server takes .1, the client .2."
  type        = string
  default     = "10.66.0.0/24"
}

variable "tunnel_cidr_ipv6" {
  description = "Private IPv6 (ULA) subnet used inside the tunnel."
  type        = string
  default     = "fd66:66::/64"
}

variable "client_config_path" {
  description = "Where to write the client config. The WireGuard app names the tunnel after the file."
  type        = string
  default     = "aws-vpn.conf"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPN server's VPC."
  type        = string
  default     = "10.80.0.0/16"
}
