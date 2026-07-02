# Trust policy: allow the Amplify service to assume this role
data "aws_iam_policy_document" "amplify_assume" {
  statement {
    effect = "Allow"

    actions = [
      "sts:AssumeRole"
    ]

    principals {
      type = "Service"

      identifiers = [
        "amplify.amazonaws.com"
      ]
    }
  }
}

# iam role
resource "aws_iam_role" "amplify" {
  name               = "${var.project}-${var.environment}-amplify-role"
  assume_role_policy = data.aws_iam_policy_document.amplify_assume.json
}

# Managed policy that grants Amplify what it needs to build and deploy
resource "aws_iam_role_policy_attachment" "amplify" {
  role       = aws_iam_role.amplify.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess-Amplify"
}

# amplify app
resource "aws_amplify_app" "this" {
    name = "${var.project}-${var.environment}-amplify-app"
    iam_service_role_arn = aws_iam_role.amplify.arn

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

    depends_on = [
    aws_iam_role_policy_attachment.amplify
    ]
}

# branch settings
resource "aws_amplify_branch" "this" {
    app_id = aws_amplify_app.this.id
    branch_name = var.branch_name
    enable_auto_build = true
    stage = var.environment == "prod" ? "PRODUCTION" : "DEVELOPMENT"
}