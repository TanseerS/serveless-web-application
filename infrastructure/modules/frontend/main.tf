# amplify app
resource "aws_amplify_app" "this" {
    name = "${var.project}-${var.environment}-amplify-app"

    repository = var.repository
    access_token = var.github_access_token

    build_spec = <<-EOT
        version: 1
        frontend:
            phases:
                preBuild:
                    commands:
                        - cd frontend
                        - npm ci
                build:
                    commands:
                        - npm run build
            artifacts:
                baseDirectory: frontend/dist
                files:
                    - '**/*'
            cache:
                paths:
                    - frontend/node_modules/**/*
    EOT

    environment_variables = {
      VITE_API_URL = var.api_uri
    }

    custom_rule {
        source = "</^[^.]+$|\\.(?!(css|gif|ico|jpg|js|png|txt|svg|woff|woff2|ttf|map|json)$)([^.]+$)/>"
        target = "/index.html"
        status = "200"
    }
}

# branch settings
resource "aws_amplify_branch" "this" {
    app_id = aws_amplify_app.this.id
    branch_name = var.branch_name
    enable_auto_build = true
    stage = var.environment == "prod" ? "PRODUCTION" : "DEVELOPMENT"
}