# Linux System Monitoring

A small Linux administration project with two tools:

- A Bash script that generates a static HTML system dashboard.
- An interactive Python script for creating local Linux user accounts.

No Python packages need to be installed.

## Requirements

- Linux with `/proc` mounted.
- Bash and common GNU/Linux utilities, including `df`, `last`, and `lastlog`.
- Python 3.9 or later for the account-creation tool.
- Root privileges to create accounts. Run the dashboard generator as root if you
  need complete account-login information.

## System dashboard

From this directory, generate or refresh the dashboard:

```bash
./generate_system_info.sh
```

The script writes `system_info.html` in this directory. The page displays:

- CPU usage sampled over one second.
- Memory usage and root filesystem space.
- System uptime.
- The four most recent login sessions reported by `last`.
- The four most recent account login records reported by `lastlog`.
- Mounted filesystems with usage **strictly greater than 30%**.

Open `system_info.html` in a browser. To view it over a local HTTP server, run:

```bash
python3 -m http.server 8000 --bind 127.0.0.1
```

Then open <http://127.0.0.1:8000/system_info.html>. Stop the server with
`Ctrl+C`. Run the generator again and reload the page to see updated metrics.
The generator can also be scheduled with cron or a systemd timer.

Login information depends on the system's `wtmp` and `lastlog` accounting
records, so entries may be missing if those records are not enabled or updated.

## Create a local user

Run the interactive account-creation tool as root:

```bash
sudo python3 useradd.py
```

It asks for a username, optional full name, approved login shell, and password,
then shows a summary and asks for confirmation before making changes. It creates
a home directory under `/home`, validates the username and shell, and requires
a confirmed password of at least 12 characters. Password input is hidden and
passed to `chpasswd` through standard input.

To walk through the prompts without creating an account:

```bash
sudo python3 useradd.py --dry-run
```

If password setup fails after `useradd` has created the account, the script
reports the issue; set the password with `sudo passwd USERNAME`.

## Deploy an EC2 instance with Terraform

The `ec2.tf` configuration launches the latest Amazon Linux 2023 x86_64 AMI in
the default VPC for the selected AWS region. It uses a `t3.micro` instance by
default, an encrypted 8 GiB `gp3` root volume, and an instance role for AWS
Systems Manager Session Manager. SSH is closed unless you explicitly configure
both an existing EC2 key pair and an administrator CIDR.

Install Terraform and configure AWS credentials with permissions to manage EC2,
VPC security groups, IAM roles and instance profiles, and Systems Manager
instance policies. From this directory, review the plan before applying:

```bash
terraform init
terraform plan
terraform apply
```

For SSH access, set `key_name` and `ssh_cidr` in a `terraform.tfvars` file (use
your own public IP with a `/32` mask), or pass them on the command line:

```bash
terraform plan \
  -var='key_name=my-existing-key-pair' \
  -var='ssh_cidr=203.0.113.10/32'
```

Pass the same `-var` options to `terraform apply`, or save them in
`terraform.tfvars`. The `.gitignore` excludes variable files and Terraform
state because they may contain environment details or sensitive values.

The default connection method is Session Manager. After applying, use the
`ssm_start_session_command` output to connect. The caller needs permission to
start SSM sessions and the instance must be able to reach Systems Manager.

This configuration assumes the selected region has a default VPC and at least
one subnet. AWS charges for running resources; when finished, remove the
instance and related resources with:

```bash
terraform destroy
```

Keep Terraform state files and any `terraform.tfvars` containing environment
details private; do not commit them to source control.
