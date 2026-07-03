# data --------------------------------------------------------------

# subnet ids of default subnet
data "aws_vpc" "default" {
  default = true

}

data "aws_subnets" "default" {
    filter {
      name = "vpc-id"
      values = [data.aws_vpc.default.id]
    }
  
}

# resources --------------------------------------------------------------

# ---------------- db ----------------
module "database" {
  source = "../../modules/database"

  project             = var.project
  environment         = var.environment
  vpc_id              = data.aws_vpc.default.id
  subnet_ids          = data.aws_subnets.default.ids
  username            = var.username
  password            = var.password

}

# ---------------- backend ----------------
module "backend" {
  source = "../../modules/backend"

  project = var.project
  environment = var.environment
  db_endpoint = module.database.db_endpoint
  password = var.password
  db_name = module.database.db_name
  db_port = module.database.db_port
  username = var.username
}

# ---------------- frontend ----------------
module "frontend" {
  source = "../../modules/frontend"

  project = var.project
  environment = var.environment
  repository = var.repository
  github_access_token = var.github_access_token
  api_uri = module.backend.api_invoke_url
  branch_name = var.branch_name
  
}