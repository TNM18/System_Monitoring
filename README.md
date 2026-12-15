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
