# ---------------------------------------------------------------------------
# Network: a small dedicated VPC with one public subnet, and only the
# WireGuard port open. No SSH: shell access goes through SSM Session Manager.
# ---------------------------------------------------------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "vpn" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  assign_generated_ipv6_cidr_block = true

  tags = {
    Name = var.name
  }
}

resource "aws_internet_gateway" "vpn" {
  vpc_id = aws_vpc.vpn.id
  tags = {
    Name = var.name
  }
}

resource "aws_subnet" "public" {
  vpc_id            = aws_vpc.vpn.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, 0)
  availability_zone = data.aws_availability_zones.available.names[0]

  ipv6_cidr_block                 = cidrsubnet(aws_vpc.vpn.ipv6_cidr_block, 8, 0)
  assign_ipv6_address_on_creation = true
  tags = {
    Name = "${var.name}-public"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.vpn.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.vpn.id
  }
  route {
    ipv6_cidr_block = "::/0"
    gateway_id      = aws_internet_gateway.vpn.id
  }
  tags = {
    Name = "${var.name}-public"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "wireguard" {
  name        = "${var.name}-sg"
  description = "WireGuard VPN server"
  vpc_id      = aws_vpc.vpn.id
}

resource "aws_vpc_security_group_ingress_rule" "wireguard" {
  security_group_id = aws_security_group.wireguard.id
  description       = "WireGuard"
  ip_protocol       = "udp"
  from_port         = var.wireguard_port
  to_port           = var.wireguard_port
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.wireguard.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "all_ipv6" {
  security_group_id = aws_security_group.wireguard.id
  ip_protocol       = "-1"
  cidr_ipv6         = "::/0"
}

# ---------------------------------------------------------------------------
# Keys. They live in the local state file, which is git-ignored.
# ---------------------------------------------------------------------------

resource "wireguard_asymmetric_key" "server" {}
resource "wireguard_asymmetric_key" "client" {}

resource "random_bytes" "preshared_key" {
  length = 32
}

locals {
  server_tunnel_ip = cidrhost(var.tunnel_cidr, 1)
  client_tunnel_ip = cidrhost(var.tunnel_cidr, 2)
  tunnel_prefix    = split("/", var.tunnel_cidr)[1]

  # IPv6 inside the tunnel uses a private (ULA) range; the server translates
  # it to its own public IPv6 address, the IPv6 exit.
  server_tunnel_ip6 = cidrhost(var.tunnel_cidr_ipv6, 1)
  client_tunnel_ip6 = cidrhost(var.tunnel_cidr_ipv6, 2)
  tunnel_prefix6    = split("/", var.tunnel_cidr_ipv6)[1]

  # A fixed address in the subnet, so the IPv6 exit survives instance rebuilds.
  exit_ipv6 = cidrhost(aws_subnet.public.ipv6_cidr_block, 100)
  arch      = contains(data.aws_ec2_instance_type.this.supported_architectures, "arm64") ? "arm64" : "amd64"
}

# ---------------------------------------------------------------------------
# Instance: Ubuntu 24.04, WireGuard + Unbound (so DNS is resolved on the
# server and the app's DNS leak check sees the exit IP as the resolver).
# ---------------------------------------------------------------------------

data "aws_ec2_instance_type" "this" {
  instance_type = var.instance_type
}

data "aws_ssm_parameter" "ubuntu_ami" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/${local.arch}/hvm/ebs-gp3/ami-id"
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ssm" {
  name               = "${var.name}-ssm"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "${var.name}-ssm"
  role = aws_iam_role.ssm.name
}

resource "aws_instance" "wireguard" {
  ami                    = nonsensitive(data.aws_ssm_parameter.ubuntu_ami.value)
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.wireguard.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm.name
  ipv6_addresses         = [local.exit_ipv6]

  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    server_private_key = wireguard_asymmetric_key.server.private_key
    client_public_key  = wireguard_asymmetric_key.client.public_key
    preshared_key      = random_bytes.preshared_key.base64
    server_address     = "${local.server_tunnel_ip}/${local.tunnel_prefix}, ${local.server_tunnel_ip6}/${local.tunnel_prefix6}"
    server_tunnel_ip   = local.server_tunnel_ip
    client_tunnel_ip   = local.client_tunnel_ip
    tunnel_cidr        = var.tunnel_cidr
    tunnel_cidr_ipv6   = var.tunnel_cidr_ipv6
    client_tunnel_ip6  = local.client_tunnel_ip6
    listen_port        = var.wireguard_port
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  tags = {
    Name = var.name
  }

  lifecycle {
    # Don't rebuild the server every time Canonical publishes a new AMI.
    ignore_changes = [ami]
  }
}

# A fixed public IP, so the app's expected exit IP stays valid across
# instance stops and rebuilds.
resource "aws_eip" "wireguard" {
  domain = "vpc"
  tags = {
    Name = var.name
  }
}

resource "aws_eip_association" "wireguard" {
  instance_id   = aws_instance.wireguard.id
  allocation_id = aws_eip.wireguard.id
}

# ---------------------------------------------------------------------------
# Client config, ready to import into the WireGuard app.
# ---------------------------------------------------------------------------

resource "local_sensitive_file" "client_config" {
  filename        = "${path.module}/${var.client_config_path}"
  file_permission = "0600"
  content = templatefile("${path.module}/templates/client.conf.tftpl", {
    client_private_key = wireguard_asymmetric_key.client.private_key
    client_address     = "${local.client_tunnel_ip}/32, ${local.client_tunnel_ip6}/128"
    dns                = local.server_tunnel_ip
    server_public_key  = wireguard_asymmetric_key.server.public_key
    preshared_key      = random_bytes.preshared_key.base64
    endpoint           = "${aws_eip.wireguard.public_ip}:${var.wireguard_port}"
  })
}
