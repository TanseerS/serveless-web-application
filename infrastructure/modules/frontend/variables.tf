variable "project" {
    description = "The name of the project."
    type        = string
    default     = "todo-app"
}

variable "environment" {
    description = "The environment for the project."
    type        = string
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

variable "api_uri" {
    description = "Api url"
    type = string
}

variable "branch_name" {
    description = "Deployment branch"
    type = string
}