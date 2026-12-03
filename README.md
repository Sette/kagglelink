# kagglelink

A streamlined solution for accessing Kaggle computational resources via SSH and VS Code, powered by Zrok for secure tunneling.

## Overview

kagglelink allows you to ssh into Kaggle and leverage those kaggle resources, or you can run kaggles notebook remotely using VSCode, with more coding support, and better development environment

```mermaid
flowchart LR
    A["Your machine<br/>ssh / VS Code"] -->|"zrok access private<br/>127.0.0.1:9191"| Z(("zrok<br/>tunnel"))
    Z -->|"zrok share private<br/>TCP :22"| K["Kaggle session<br/>sshd + GPU"]
```

## Requirements

1. A zrok account on the **Starter** plan ([myzrok.io](https://myzrok.io/)) and its token. The Starter plan allows two environments, so one Kaggle session at a time plus your machine.
2. `zrok` v1 installed on your machine (see [Client Setup](#client-setup)).
3. An SSH key pair on your machine (see [How to setup public key?](#how-to-setup-public-key)).
4. A Kaggle notebook with **Internet on** (needed to download the setup) and a GPU if you want one.

## Step by step

Once (per machine):

1. Create the zrok account, switch to the Starter plan and create a token.
2. Install zrok locally and run `zrok enable <zrok-token>` ([Client Setup](#client-setup)).
3. Create an SSH key and add the `Host Kaggle` block to `~/.ssh/config` ([SSH Configuration](#ssh-configuration)).

Every Kaggle session (the tunnel token changes each time):

1. **Kaggle:** open a notebook, turn Internet on (and a GPU, if needed). Store `ZROK_TOKEN` and `PUBKEY` in *Add-ons → Secrets*.
2. **Kaggle:** run the setup in a cell (below). Wait for `SSH key login self-test: OK` and the zrok share token printed at the end.
3. **Local:** `zrok access private <share_token>` and leave that terminal open (it listens on `127.0.0.1:9191`).
4. **Local:** `ssh Kaggle`. Copy files with `rsync -av file Kaggle:/kaggle/working/`.
5. When the session ends (about 9 h), repeat from step 1; the share token is new, the port and your SSH config stay the same.

## Quick Setup

Paste this into a Kaggle cell. The public key is **one** argument, so keep the quotes:

```python
from kaggle_secrets import UserSecretsClient
import subprocess
s = UserSecretsClient()
subprocess.run(
    "curl -sS https://raw.githubusercontent.com/sette/kagglelink/refs/heads/main/setup.sh"
    f" | bash -s -- -k '{s.get_secret('PUBKEY')}' -t '{s.get_secret('ZROK_TOKEN')}'",
    shell=True,
)
```

Or, without Secrets (the token then stays in the notebook text, so keep the notebook private):

```bash
!curl -sS https://raw.githubusercontent.com/sette/kagglelink/refs/heads/main/setup.sh | bash -s -- -k 'ssh-ed25519 AAAA... comment' -t <zrok_token>
```

> [!NOTE]
>
> `-k` takes the content of your **public** key file (`cat ~/.ssh/id_ed25519_kaggle.pub`) and `-t` your zrok token.
> The setup prints the fingerprint it authorizes; it should match `ssh-keygen -lf ~/.ssh/id_ed25519_kaggle.pub`.

The cell keeps running while the tunnel is open (do not stop it). Wait for the setup to finish, you should see something like this at the end

![Image](https://github.com/user-attachments/assets/22f564f3-8622-4c6c-bb82-9c9c63dd322a)

### How to setup public key?

Generate a new SSH key pair on your local machine (if you haven't already):

```bash
ssh-keygen -t ed25519 -C "kaggle_remote_ssh" -f ~/.ssh/id_ed25519_kaggle
cat ~/.ssh/id_ed25519_kaggle.pub   # this is what goes in -k / the PUBKEY secret
```

### How to get zrok token?

Create your zrok account, if you haven't already, go [here](https://myzrok.io/billing) and change your plan to Starter plan, and then create a new token. Finally visit [https://api-v1.zrok.io](https://api-v1.zrok.io/), you should setup and get your token there

> [!NOTE]
>
> The setup installs the zrok **v1** client (default `1.1.13`), the same major version as `zrok-bin` on the
> local machine and the one that works with tokens from `api-v1.zrok.io`. The `latest` release is now zrok v2
> (its tarball ships `zrok2`, not `zrok`), which broke the install. To try another version, set
> `ZROK_VERSION=x.y.z` before running `setup.sh`.

## Alternative tunnel: ngrok

If zrok is unavailable, pass an ngrok authtoken with `-n` instead of `-t`:

```bash
!curl -sS https://raw.githubusercontent.com/sette/kagglelink/refs/heads/main/setup.sh | bash -s -- -k '<public_key_string>' -n <ngrok_authtoken>
```

The cell prints `ssh -p <port> root@<host>`; put that host and port in your `~/.ssh/config` and connect
as usual. No client is needed locally. Authentication is still by public key. Notes: ngrok may ask for a
verified account (card) and the free plan caps data transfer. Use only one of `-t` and `-n`.
Keep tokens in Kaggle Secrets, not in the notebook text.

## Troubleshooting: `Permission denied (publickey)`

The setup now checks key login itself and prints what it installed:

- `Authorizing key: <bits> SHA256:...` is the fingerprint of the key passed with `-k`. Compare it with
  `ssh-keygen -lf ~/.ssh/<your key>.pub`; if they differ, you passed another key.
- Quote the key as one argument: `-k 'ssh-ed25519 AAAA... comment'`. A key that lost its body is rejected
  with an error instead of being installed.
- The sshd settings go in `/etc/ssh/sshd_config.d/00-kagglelink.conf` (sshd keeps the first value of each
  directive, so appending to the end of `sshd_config` lost to earlier settings). The effective values are
  printed, and the setup ends with `SSH key login self-test: OK` or fails with diagnostics.
- The key is written to `/root/.ssh/authorized_keys` (sshd reads root's home) as well as `$HOME/.ssh`.

## Client Setup

After completing the Kaggle setup, you'll receive a token. Follow these steps on your local machine:

1. Install Zrok locally by following the [official installation guide](https://docs.zrok.io/docs/guides/install/).

   For Arch-based distributions, you can use:
   ```bash
   yay -S zrok-bin
   ```

2. Enable zrok in your local machine
      ```bash
      zrok enable <zrok-token>
      ```

3. Access your Kaggle instance using the share token printed by the setup (keep this terminal open):
   ```bash
   zrok access private <the_token_from_kaggle>
   ```

4. This will open a dashboard displaying your connection details, including a local address like `127.0.0.1:9191`.

## SSH Connection

*For VSCode check out the [old instrunction](https://github.com/bhdai/kagglelink/blob/ngrok/README.md#connect-via-ssh) (will update this eventually)*

Connect to your Kaggle instance via SSH:

```bash
ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -i ~/.ssh/id_ed25519_kaggle -p 9191 root@127.0.0.1
```

Note: The port (e.g., 9191) generally remains consistent across sessions, so no need to adjust it for each new instance.

### SSH Configuration

To simplify future connections, add this configuration to your `~/.ssh/config` file:

```
Host Kaggle
    HostName 127.0.0.1
    UserKnownHostsFile /dev/null
    StrictHostKeyChecking no
    IdentityFile ~/.ssh/id_ed25519_kaggle
    IdentitiesOnly yes
    Port 9191
    User root
```

With this configuration, you can simply use `ssh Kaggle` to connect.

## File Transfer with Rsync

Transfer files between your local machine and Kaggle instance:

```bash
# From local to remote
rsync -e "ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -i ~/.ssh/id_ed25519_kaggle -p 9191" <path_to_local_file> root@127.0.0.1:/kaggle/working

# From remote to local
rsync -e "ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -i ~/.ssh/id_ed25519_kaggle -p 9191" root@127.0.0.1:<path_to_remote_file> <local_destination_path>
```

> [!NOTE]
>
> If you're using the Starter plan, they only offer 2 environment connection on this plan one for you local machine, one for kaggle instance. While the script will automatically release the Kaggle instance when you turn off Kaggle, but it's best to check [https://api-v1.zrok.io/](https://api-v1.zrok.io/) to make sure your local machine is connected and there are no other active connections before running the script again.

## License

This project is licensed under the Apache License 2.0 - see the [LICENSE](LICENSE) file for details.
