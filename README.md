<div align="center">

# Serverless Web Application on AWS

### One `terraform apply` per environment

[![Terraform](https://img.shields.io/badge/Terraform-~%3E%201.15-844FBA?logo=terraform&logoColor=white)](https://developer.hashicorp.com/terraform)
[![AWS Provider](https://img.shields.io/badge/AWS%20Provider-~%3E%206.0-FF9900?logo=amazonwebservices&logoColor=white)](https://registry.terraform.io/providers/hashicorp/aws/latest)
[![Lambda](https://img.shields.io/badge/Runtime-Node.js%2022-339933?logo=nodedotjs&logoColor=white)](backend/)
[![React](https://img.shields.io/badge/Frontend-React%2018%20%2B%20Vite-61DAFB?logo=react&logoColor=black)](frontend/)
[![Region](https://img.shields.io/badge/Region-ap--south--1-232F3E?logo=amazonwebservices&logoColor=white)](#)

</div>

A full-stack tasks (todo) app deployed on AWS. The app itself is small on purpose. The reason this
repo exists is the Terraform in [`infrastructure/`](infrastructure/): reusable modules, three isolated
environments (dev, staging and prod), remote state on S3 with native locking, and module outputs wired
into module inputs so the database, backend and frontend come up in the right order.

![Architecture: GitHub triggers Amplify builds; users hit the React app on Amplify, which calls API Gateway, which invokes a Lambda function that talks to RDS MySQL](assets/architecture-diagram.png)

## Contents

- [How it works](#how-it-works)
- [Repository layout](#repository-layout)
- [Infrastructure design](#infrastructure-design)
- [Deploying it yourself](#deploying-it-yourself)
- [What gets created](#what-gets-created)
- [The app itself](#the-app-itself)
- [Running it locally](#running-it-locally)
- [Trade-offs](#trade-offs)
- [Roadmap](#roadmap)

## How it works

A user opens the React app, served by Amplify. The app calls a REST API on API Gateway, and every
route is proxied to a single Lambda function running the Express API through
`@vendia/serverless-express`. Sequelize talks to RDS MySQL from there.

Deployments are split in two. Pushing to GitHub triggers an Amplify build of the frontend, since
CI/CD comes with Amplify out of the box. Backend and infrastructure changes go out with
`terraform apply`: Terraform re-zips [`backend/`](backend/) whenever the source changes and updates
the Lambda in place.

Nothing is hardcoded between the tiers. Terraform threads the outputs of one module into the inputs
of the next and derives the build order from those references:

```
module.database  ──(db_endpoint, db_name, db_port)──▶  module.backend
module.backend   ──(api_invoke_url)────────────────▶  module.frontend  (baked in as VITE_API_URL)
```

## Repository layout

```
serverless-web-application/
├── frontend/                        # React 18 + Vite SPA, calls the API via VITE_API_URL
├── backend/                         # Express + Sequelize API, packaged for Lambda
│   ├── server.js                    #   serverless-express handler, no app.listen
│   ├── db.js                        #   Sequelize connection built from env vars
│   ├── models/task.js
│   └── routes/tasks.js
├── assets/                          # architecture diagram and console screenshots
└── infrastructure/                  # where the actual work is
    ├── bootstrap/                   # run once, creates the S3 state bucket
    │   ├── main.tf
    │   └── variables.tf
    ├── modules/                     # reusable building blocks, no state of their own
    │   ├── database/                #   RDS MySQL, security group, subnet group
    │   ├── backend/                 #   Lambda, API Gateway, IAM, code packaging
    │   └── frontend/                #   Amplify app, branch, IAM
    └── environments/                # one folder per environment, one state file each
        ├── dev/
        │   ├── main.tf              #   wires the three modules together
        │   ├── providers.tf         #   Terraform ~> 1.15, AWS provider ~> 6.0
        │   ├── backend.tf           #   S3 backend, key = dev/terraform.tfstate
        │   ├── variables.tf
        │   └── terraform.tfvars.example   # committed. the real tfvars is gitignored
        ├── staging/                 # same shape as dev
        └── prod/                    # same shape as dev
```

## Infrastructure design

### 1. Bootstrapping the state bucket

Remote state needs an S3 bucket, but that bucket has to come from somewhere.
[`infrastructure/bootstrap/`](infrastructure/bootstrap/) is a tiny run-once root module with local
state. It creates the state bucket, named `todo-app-statefile-<account-id>` using the
`aws_caller_identity` data source, so the name is globally unique without hardcoding anything.
The bucket gets versioning (state history is what saves you when an apply goes wrong), full
public-access blocking and AES-256 encryption.

### 2. Remote state

Each environment points at the same bucket but writes its own state key, so an apply in dev can
never touch prod:

```hcl
terraform {
  backend "s3" {
    bucket       = "todo-app-statefile-<account-id>"
    key          = "dev/terraform.tfstate"   # staging/... and prod/... for the others
    region       = "ap-south-1"
    encrypt      = true
    use_lockfile = true
  }
}
```

> [!NOTE]
> `use_lockfile` enables S3-native state locking (Terraform 1.10 and later). Concurrent applies get
> blocked by a lock object in the bucket itself, so there is no DynamoDB lock table to manage.

Here is the bucket after all three environments have been initialized, one prefix per state file:

![S3 state bucket with dev/, prod/ and staging/ folders, versioning and encryption enabled](assets/result-s3.png)

### 3. The modules

The modules carry no provider config and no backend, which keeps them reusable. Resource names all
come from `${var.project}-${var.environment}-...`, so the same code stamps out `todo-app-dev-*`,
`todo-app-staging-*` and `todo-app-prod-*`.

#### [`modules/database`](infrastructure/modules/database/)

| Resource | Notes |
|---|---|
| `aws_db_instance` | MySQL 8.0 on `db.t3.micro` with 20 GB of gp3 storage, sized for the free tier |
| `aws_db_subnet_group` | Spans the default VPC's subnets |
| `aws_security_group` | Inbound MySQL on 3306, currently open to the world (a demo shortcut, see [trade-offs](#trade-offs)) |

Outputs `db_endpoint`, `db_name` and `db_port`, which the backend module consumes.

#### [`modules/backend`](infrastructure/modules/backend/)

| Resource | Notes |
|---|---|
| `archive_file` (data) | Zips [`backend/`](backend/) at plan time. `source_code_hash` means the Lambda only updates when the code actually changed |
| `aws_lambda_function` | Node.js 22.x, 512 MB, 30 s timeout, DB connection details injected as environment variables |
| `aws_iam_role` + attachment | Execution role with `AWSLambdaBasicExecutionRole` for CloudWatch Logs |
| `aws_api_gateway_rest_api` | Regional REST API with `/api/health`, `/api/tasks` and `/api/tasks/{id}` |
| Methods + integrations | All 8 route/method pairs (including OPTIONS for CORS preflight) generated from one `locals` map with `for_each`, each an `AWS_PROXY` integration |
| Deployment + stage | The stage is named after the environment. A `sha1(jsonencode(...))` trigger forces a redeploy when routing changes, because otherwise API Gateway keeps serving the old config without complaint |
| `aws_lambda_permission` | Lets API Gateway invoke the function |

Outputs `api_invoke_url`, which the frontend module consumes.

#### [`modules/frontend`](infrastructure/modules/frontend/)

| Resource | Notes |
|---|---|
| `aws_amplify_app` | Connected to the GitHub repo, with an inline build spec: `npm ci` and `npm run build` in `frontend/`, artifacts from `frontend/dist` |
| App environment variable | `VITE_API_URL` is set to the API Gateway invoke URL, so the frontend learns its backend address from Terraform at build time |
| SPA rewrite rule | Deep links fall back to `index.html` |
| `aws_amplify_branch` | Auto-build on push. The branch stage is PRODUCTION for prod and DEVELOPMENT otherwise |
| `aws_iam_role` | Service role with the `AdministratorAccess-Amplify` managed policy |

Outputs `app_domain` and `app_url`.

### 4. The environments

There isn't much inside each environment folder, and that's deliberate. It looks up the default VPC
and its subnets with data sources, calls the three modules, and feeds them values from its own
`terraform.tfvars`. The real tfvars stays out of git. A committed
[`terraform.tfvars.example`](infrastructure/environments/dev/terraform.tfvars.example) documents
every variable you need to fill in. Promoting a change from dev to staging to prod means changing
directory and applying again, not editing module code.

### Terraform techniques used

- The bootstrap pattern for remote state, with the bucket name derived from the account ID
- S3-native state locking through `use_lockfile`, no DynamoDB table
- Module composition where outputs feed inputs and the dependency graph falls out of that
- `for_each` over a `locals` map to generate all 8 API Gateway method and integration pairs
- API redeployments triggered by a hash of the routing config, with `create_before_destroy` so the stage never has a gap
- `archive_file` plus `source_code_hash`, so application code ships only when it changes
- Data sources (`aws_vpc`, `aws_subnets`, `aws_caller_identity`, `aws_iam_policy_document`) instead of hardcoded IDs
- `sensitive = true` on the password and token variables
- Pinned versions (Terraform `~> 1.15.0`, AWS provider `~> 6.0`) and committed lock files

## Deploying it yourself

You need an AWS account with credentials configured, Terraform `~> 1.15`, and a GitHub personal
access token that can read your fork and create webhooks. Amplify uses the token to set up builds.

**1. Bootstrap the state bucket** (once per AWS account)

```bash
cd infrastructure/bootstrap
terraform init
terraform apply
```

**2. Point the environments at your bucket.** Backend blocks can't take variables, so the bucket
name is a literal. Edit `backend.tf` in each environment and set `bucket` to the name the bootstrap
printed, `todo-app-statefile-<your-account-id>`.

**3. Deploy an environment**

```bash
cd infrastructure/environments/dev
cp terraform.tfvars.example terraform.tfvars   # fill in DB password, repo URL, GitHub token, branch
terraform init
terraform plan
terraform apply
```

RDS takes a few minutes to come up. The result is 28 resources from one command:

![terraform apply output showing API Gateway integrations, deployment, stage and Amplify app created, ending with Apply complete, 28 added](assets/terminal-output.png)

**4. Trigger the first frontend build.** Amplify only builds on new commits, so push something to
the configured branch after the apply. An empty commit does the job, and this repo's history has a
few of those. If the Amplify console shows "Update required" on the app, reconnect the GitHub
authorization once and push again.

**5. Check it's alive**

```bash
curl https://<api-id>.execute-api.ap-south-1.amazonaws.com/dev/api/health
# {"status":"ok","database":"connected"}
```

Staging and prod work the same way from their own folders. `terraform destroy` in an environment
folder tears that environment down.

> [!WARNING]
> RDS is the only always-on cost here. `db.t3.micro` is free-tier eligible, but if you're only
> exploring, destroy when you're done.

## What gets created

Everything below came from the same modules, applied once per environment.

Three Lambda functions on Node.js 22, deployed from the Terraform-built zip:

![Lambda console showing todo-app-dev, todo-app-staging and todo-app-prod functions on Node.js 22.x](assets/result-lambda.png)

Three regional REST APIs, each with a stage named after its environment:

![API Gateway console showing todo-app-dev, todo-app-staging and todo-app-prod REST APIs](assets/result-api-gateway.png)

A MySQL instance per environment:

![RDS console showing todo-app-dev-rds, todo-app-staging-rds and todo-app-prod-rds MySQL instances](assets/result-db.png)

And the Amplify apps, connected to GitHub and building on push:

![Amplify console showing the todo-app dev and staging apps connected to the repository](assets/result-amplify.png)

## The app itself

Five routes, one Lambda. API Gateway matches the method and path, Express does the routing inside
the function.

| Method | Path | Description |
|--------|------------------|--------------------------------|
| GET | `/api/health` | Liveness plus DB connectivity |
| GET | `/api/tasks` | List all tasks |
| POST | `/api/tasks` | Create a task `{ title }` |
| PUT | `/api/tasks/:id` | Update `{ title, completed }` |
| DELETE | `/api/tasks/:id` | Delete a task |

CORS is handled by the Express `cors` middleware plus the OPTIONS methods in API Gateway (the git
history remembers the CORS debugging). On its first request, each Lambda container runs
`sequelize.sync()`, which creates the `tasks` table, so there is no manual schema step.

## Running it locally

```bash
# backend (needs a local MySQL, see backend/.env.example)
cd backend && npm install && cp .env.example .env && npm run dev

# frontend (talks to http://localhost:3000 unless VITE_API_URL says otherwise)
cd frontend && npm install && npm run dev
```

## Trade-offs

This is a demo build and some corners are cut on purpose. The left column is the shortcut, the
right column is what production would look like:

| Shortcut here | Production version |
|---|---|
| RDS is publicly accessible and the security group allows 3306 from `0.0.0.0/0` | Private subnets, Lambda inside the VPC, security group scoped to the Lambda's |
| DB credentials live in Lambda env vars and `terraform.tfvars` | Secrets Manager or SSM Parameter Store, with rotation |
| Default VPC found via data sources | A purpose-built VPC module with private subnets and NAT |
| State bucket name hardcoded in each `backend.tf` | Partial backend config through `terraform init -backend-config` |
| Single AZ, `db.t3.micro`, `skip_final_snapshot` | Multi-AZ, deletion protection, final snapshots |
| No root-level outputs, URLs get read from the console | Expose `api_invoke_url` and `app_url` as root outputs |

## Roadmap

- [ ] GitHub Actions pipeline: fmt, validate and plan on PRs, apply on merge
- [ ] Root-level outputs per environment (`api_invoke_url`, `app_url`)
- [ ] Secrets Manager for the DB credentials
- [ ] A proper VPC with private subnets and the Lambda inside it
- [ ] tflint and checkov, plus terraform-docs for the modules
- [ ] Custom domain and CloudWatch alarms

<div align="center">

Built by [@TanseerS](https://github.com/TanseerS)

</div>
