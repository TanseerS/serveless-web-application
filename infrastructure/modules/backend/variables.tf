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

variable "db_endpoint" {
  description = "DB host"
  type = string
}

variable "db_name" {
    description = "DB name"
    type = string
}

variable "db_port" {
    description = "DB port"
    type = number
}