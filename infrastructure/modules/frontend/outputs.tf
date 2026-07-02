output "app_domain" {
    value = aws_amplify_app.this.default_domain
}

output "app_url" {
  value       = "https://${aws_amplify_branch.this.branch_name}.${aws_amplify_app.this.default_domain}"
  description = "Full URL to the deployed branch"
}