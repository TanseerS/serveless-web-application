# lambda ------------------------------------------------------

# Trust policy (who can assume the role)
data "aws_iam_policy_document" "this" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }

    actions = ["sts:AssumeRole"]
  }
}

# Lambda execution role
resource "aws_iam_role" "this" {
  name               = "${var.project}-${var.environment}-lambda-execution-role"
  assume_role_policy = data.aws_iam_policy_document.this.json
}

# Attach AWS managed CloudWatch Logs policy
resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# generate arhive 
data "archive_file" "this" {
  type        = "zip"
  source_dir  = "${path.module}/../../../backend"
  output_path = "${path.module}/../../build/function.zip"
}

# lambda function
resource "aws_lambda_function" "this" {
  filename      = data.archive_file.this.output_path
  function_name = "${var.project}-${var.environment}-lambda-function"
  role          = aws_iam_role.this.arn
  handler       = "server.handler"
  source_code_hash = data.archive_file.this.output_base64sha256

  runtime = "nodejs22.x"
  timeout = 30
  memory_size = 512
  architectures = [ "x86_64" ]

  depends_on = [ aws_iam_role_policy_attachment.lambda_logs ]

  environment {
    variables = {
      ENVIRONMENT = var.environment
      PORT        = "3000"
      DB_PORT     = var.db_port
      DB_HOST     = var.db_endpoint
      DB_NAME     = var.db_name
      DB_USER     = var.username
      DB_PASSWORD = var.password
    }
  }

  tags = {
    Environment = var.environment
    Application = var.project
  }
}

# api-gateway ------------------------------------------------------

# rest api
resource "aws_api_gateway_rest_api" "this" {
  name = "${var.project}-${var.environment}-rest-api"
  description = "Rest Api's for ${var.environment} environment"

  endpoint_configuration {
    types = [ "REGIONAL" ]
  }
  
}

# api routes
resource "aws_api_gateway_resource" "api" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id = aws_api_gateway_rest_api.this.root_resource_id
  path_part = "api"
}

resource "aws_api_gateway_resource" "health" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id = aws_api_gateway_resource.api.id
  path_part = "health"
}

resource "aws_api_gateway_resource" "tasks" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id = aws_api_gateway_resource.api.id
  path_part = "tasks"
}

resource "aws_api_gateway_resource" "task_by_id" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id = aws_api_gateway_resource.tasks.id
  path_part = "{id}"
}

# api method and integration
locals {
  routes = {
    health_get   = { resource_id = aws_api_gateway_resource.health.id,  http_method = "GET" }
    health_options = { resource_id = aws_api_gateway_resource.health.id, http_method = "OPTIONS" }
    tasks_get    = { resource_id = aws_api_gateway_resource.tasks.id,   http_method = "GET" }
    tasks_post   = { resource_id = aws_api_gateway_resource.tasks.id,   http_method = "POST" }
    tasks_options   = { resource_id = aws_api_gateway_resource.tasks.id,   http_method = "OPTIONS" }
    task_put     = { resource_id = aws_api_gateway_resource.task_by_id.id, http_method = "PUT" }
    task_delete  = { resource_id = aws_api_gateway_resource.task_by_id.id, http_method = "DELETE" }
    task_options    = { resource_id = aws_api_gateway_resource.task_by_id.id, http_method = "OPTIONS" }
  }
}

resource "aws_api_gateway_method" "this" {
  for_each = local.routes
  rest_api_id = aws_api_gateway_rest_api.this.id
  resource_id = each.value.resource_id
  http_method = each.value.http_method
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "this" {
  for_each = local.routes
  rest_api_id = aws_api_gateway_rest_api.this.id
  resource_id = each.value.resource_id
  http_method = aws_api_gateway_method.this[each.key].http_method
  integration_http_method = "POST"
  type = "AWS_PROXY"
  uri = aws_lambda_function.this.invoke_arn
}

# api deployment
resource "aws_api_gateway_deployment" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id

  # force a redeploy whenever routing changes. Without this, edits to methods/integrations don't get deployed and you silently serve the old config
  triggers = {
    redeploy = sha1(jsonencode([
      aws_api_gateway_resource.api.id,
      aws_api_gateway_resource.health.id,
      aws_api_gateway_resource.tasks.id,
      aws_api_gateway_resource.task_by_id.id,
      aws_api_gateway_method.this,
      aws_api_gateway_integration.this,
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [ aws_api_gateway_integration.this, aws_api_gateway_integration.this ]
} 

# stage
resource "aws_api_gateway_stage" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  deployment_id = aws_api_gateway_deployment.this.id
  stage_name = var.environment
}

# update lambda permission to allow api-gateway to invoke itself
resource "aws_lambda_permission" "apigw" {
  statement_id = "AllowAPIGatewayInvoke"
  action = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this.function_name
  principal = "apigateway.amazonaws.com"
  source_arn = "${aws_api_gateway_rest_api.this.execution_arn}/*/*"
}