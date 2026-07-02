variable "region" {
    description = "Region for dev environment"
    type = string
    default = "ap-south-1"
  
}

variable "project" {
    description = "The name of the project."
    type        = string
    default     = "todo-app"
}

variable "environment" {
    description = "The environment for the project."
    type        = string
}

variable "username" {
    description = "The username for the database."
    type        = string
    default     = "admin"
}

variable "password" {
    description = "The password for the database."
    type        = string
    sensitive   = true
}

variable "repository" {
    description = "GitHub repo"
    type = string
}

variable "github_access_token" {
    description = "GitHub token to allow amplify to connect to repo"
    type = string
    sensitive = true
}

variable "branch_name" {
    description = "Deployment branch"
    type = string
}