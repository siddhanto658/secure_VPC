# Production-Grade AWS VPC (Terraform IaC)

A reproducible, defense-in-depth 3-tier AWS VPC architecture defined in Terraform (`ap-south-1` default) following AWS Well-Architected Framework security practices.

![AWS](https://img.shields.io/badge/AWS-VPC-orange) ![Terraform](https://img.shields.io/badge/Terraform-1.6+-blue) ![Security](https://img.shields.io/badge/Defense_in_Depth-NACL_+_SG_+_SSM-green)

---

## Project Overview

This project implements a **3-tier, dual-AZ AWS VPC** completely managed as Infrastructure as Code with Terraform:

| Risk | Mitigation in Terraform |
|---|---|
| Manual console drift | Full network, routing, endpoints, NACLs, SGs, and Flow Logs codified in `terraform/` |
| Flat network exposure | 3 isolated subnet tiers (`public`, `private`, `data`) across 2 AZs (`ap-south-1a`, `ap-south-1b`) |
| Exposed SSH port 22 | Bastion SSH disabled by default (`allowed_ssh_cidrs = []`); private access via SSM Session Manager endpoints |
| Missing audit visibility | VPC Flow Logs (`ALL` traffic) configurable to CloudWatch Logs or encrypted/versioned S3 |
| Public internet transit for AWS APIs | S3 & DynamoDB Gateway Endpoints + Secrets Manager & SSM Interface Endpoints |

> **Reproducibility & Cost Note:** Live AWS resources (notably NAT Gateways and Interface VPC Endpoints) are spun up on demand via `terraform apply` and torn down via `terraform destroy` between validation labs to prevent idle hourly charges. Every resource in the architecture below is fully reproducible from the Terraform configuration in [`terraform/`](terraform/).

---

## Architecture

```text
+-------------------------------------------------------------------------------+
|                         AWS REGION (ap-south-1)                               |
|                                                                               |
|  +-------------------------------------------------------------------------+  |
|  |                         VPC (10.0.0.0/16)                               |  |
|  |                                                                         |  |
|  |  AZ-A (ap-south-1a)                    AZ-B (ap-south-1b)               |  |
|  |  +-------------------------------+     +-------------------------------+|  |
|  |  | Public Subnet (10.0.1.0/24)   |     | Public Subnet (10.0.2.0/24)   ||  |
|  |  |  - ALB  - NAT Gateway A       |     |  - ALB  - NAT Gateway B       ||  |
|  |  +---------------+---------------+     +---------------+---------------+|  |
|  |                  | Outbound via NAT                    | Outbound       |  |
|  |  +---------------v---------------+     +---------------v---------------+|  |
|  |  | Private Subnet (10.0.10.0/24) |     | Private Subnet (10.0.20.0/24) ||  |
|  |  |  - App Tier  - VPCE (SSM/SM)  |     |  - App Tier  - VPCE (SSM/SM)  ||  |
|  |  +---------------+---------------+     +---------------+---------------+|  |
|  |                  | DB Port 5432                        | DB Port 5432   |  |
|  |  +---------------v---------------+     +---------------v---------------+|  |
|  |  | Data Subnet (10.0.100.0/24)   |     | Data Subnet (10.0.200.0/24)   ||  |
|  |  |  - Databases (No Internet)    |     |  - Databases (No Internet)    ||  |
|  |  +-------------------------------+     +-------------------------------+|  |
|  |                                                                         |  |
|  +-------------------------------------------------------------------------+  |
|        ^                                              |                       |
|        | Internet Gateway (IGW)                       v                       |
|  Public Internet                              VPC Flow Logs (CW / S3)         |
+-------------------------------------------------------------------------------+
```

---

## Repository Structure

| File | Description |
|---|---|
| [`terraform/main.tf`](terraform/main.tf) | Terraform version (`>= 1.6.0`), AWS provider `~> 5.0`, default tags, local backend |
| [`terraform/vpc.tf`](terraform/vpc.tf) | Core VPC, public/private/data subnets, IGW, NAT Gateways, and route tables via `terraform-aws-modules/vpc/aws` (`5.0.0`) |
| [`terraform/security-groups.tf`](terraform/security-groups.tf) | Stateful SG chain (`alb` -> `app` -> `db`), optional `bastion` SG, and `vpc_endpoints` SG |
| [`terraform/nacls.tf`](terraform/nacls.tf) | Stateless subnet-tier Network ACLs for Public, Private, and Data subnets |
| [`terraform/endpoints.tf`](terraform/endpoints.tf) | Gateway Endpoints (S3, DynamoDB) and Interface Endpoints (Secrets Manager, SSM, SSM Messages) |
| [`terraform/flow-logs.tf`](terraform/flow-logs.tf) | VPC Flow Logs supporting `cloudwatch` (log group + least-scoped IAM role) or `s3` (versioned + SSE-AES256 + PAB) |
| [`terraform/variables.tf`](terraform/variables.tf) | Input variables and validation rules |
| [`terraform/outputs.tf`](terraform/outputs.tf) | VPC, subnet, gateway, route table, and security group outputs |
| [`terraform/terraform.tfvars.example`](terraform/terraform.tfvars.example) | Sanitized example variable file (copy to gitignored `terraform.tfvars`) |
| [`.github/workflows/terraform-ci.yml`](.github/workflows/terraform-ci.yml) | Automated CI check running `terraform fmt -check`, `terraform init -backend=false`, and `terraform validate` |
| [`docs/architecture.md`](docs/architecture.md) | Deep-dive architecture and traffic flow documentation |

---

## Quick Start (Terraform)

### Prerequisites

- AWS Account & IAM credentials with VPC/IAM/CloudWatch permissions
- Terraform `>= 1.6.0`
- AWS CLI v2

### Deploy

```bash
git clone https://github.com/siddhanto658/secure_VPC.git
cd secure_VPC/terraform

cp terraform.tfvars.example terraform.tfvars
# Customize variables if needed (terraform.tfvars is gitignored)

terraform init
terraform fmt -check -recursive
terraform validate
terraform plan
terraform apply
```

### Teardown (Avoid Idle NAT / VPCE Charges)

```bash
terraform destroy
```

---

## Security Controls

### 1. Security Group Chain & SSM-First Access

| Security Group | Inbound | Outbound | Purpose |
|---|---|---|---|
| `alb` | TCP 443 & 80 from `0.0.0.0/0` | TCP 8080 -> `app` SG | Public load balancer |
| `app` | TCP 8080 from `alb` SG; TCP 22 from `bastion` SG | TCP 5432 -> `db` SG; TCP 443 outbound | Application instances |
| `db` | TCP 5432 from `app` SG | Local VPC CIDR only | Isolated database tier |
| `bastion` | Disabled by default (`allowed_ssh_cidrs = []`); optional explicit admin CIDR | All outbound | Optional break-glass bastion |
| `vpc_endpoints` | TCP 443 from `app` SG | Default | Interface VPC Endpoints (SSM / Secrets Manager) |

### 2. Subnet Design (`10.0.0.0/16`)

| Tier | AZ A (`ap-south-1a`) | AZ B (`ap-south-1b`) | Routing |
|---|---|---|---|
| Public | `10.0.1.0/24` | `10.0.2.0/24` | `0.0.0.0/0` -> Internet Gateway |
| Private (App) | `10.0.10.0/24` | `10.0.20.0/24` | `0.0.0.0/0` -> NAT Gateway + Gateway Endpoints |
| Data (DB) | `10.0.100.0/24` | `10.0.200.0/24` | VPC local + Gateway Endpoints only (no internet route) |

### 3. VPC Flow Logs

Configured via `enable_vpc_flow_logs` (`true`/`false`) and `flow_logs_destination` (`"cloudwatch"` or `"s3"`):
- **`cloudwatch`:** Provisions `/aws/vpc/flow-logs` (30-day retention) with a dedicated IAM role scoped to the log group ARN.
- **`s3`:** Provisions a private S3 bucket with Versioning, SSE-AES256, and Public Access Block enabled.

---

## Verification Commands

```bash
# Verify VPC & subnets after terraform apply
aws ec2 describe-vpcs --vpc-ids "$(terraform output -raw vpc_id)"
aws ec2 describe-subnets --filters "Name=vpc-id,Values=$(terraform output -raw vpc_id)"

# Verify Flow Logs in CloudWatch (when flow_logs_destination = "cloudwatch")
aws logs describe-log-groups --log-group-name-prefix /aws/vpc/flow-logs

# Start an AWS SSM Session Manager shell into a private instance (no SSH/public IP required)
aws ssm start-session --target "<PRIVATE_INSTANCE_ID>"
```

---

## Author

Built by **[siddhanto658](https://github.com/siddhanto658)** — MIT License ([LICENSE](LICENSE))
