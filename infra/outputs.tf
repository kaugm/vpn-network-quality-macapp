output "exit_ip" {
  description = "Public IP your traffic leaves from. Add it to the app's expected exit IPs."
  value       = aws_eip.wireguard.public_ip
}

output "exit_ipv6" {
  description = "Public IPv6 address your IPv6 traffic leaves from. Add it to the app's expected exit IPs too."
  value       = local.exit_ipv6
}

output "client_config" {
  description = "WireGuard client config to import into the WireGuard app."
  value       = abspath(local_sensitive_file.client_config.filename)
}

output "instance_id" {
  value = aws_instance.wireguard.id
}

output "ssm_shell" {
  description = "Open a shell on the server (needs the Session Manager plugin)."
  value       = "aws ssm start-session --region ${var.region} --target ${aws_instance.wireguard.id}"
}
