# qbittorrent-PIA-seedbox Deployement Script

This script has been written for Debian or Ubuntu based virtual hosts running on an Unraid server. It uses the excellent https://github.com/binhex/arch-qbittorrentvpn and aims to simplify deployement including PIA VPN access. Using a dedicated VM rather than docker provides an easy approach to avoid configuration clashes between multiple docker images, all be it with slightly higher overhead.

## Requirements
As this is a specific tool, it does make some assumptions and has requirements.

* Host target system is Unraid running a VM based on Debian or Ubuntu.
* A Virtiofs share is exposed to the VM named "Unraid".
* VPN provider is PIA, and script will prompt for Userid and Password.

## Deployment
The main deploy-seedbox.sh when executed by root or sudo will proceed through the following tasks.

* Gathers information through either defaults or shell variables.
* Confirms the target user exists.
* Ensures the installation directory exists.
* Checks that the specified Virtiofs share is present, and if so mounts it to the download directory.
* Using apt installs the dependencies:
  - docker.io
  - docker-compose
  - curl
  - unzip
  - jq 
* Confirms the docker services are enabled and started.
* Generates the directories for the docker container.
* Checks for an existing .env file, with VPN credentials.
  - If it doesn't exist, asks for the relevant information and writes the file.
* Generates the docker-compose.yaml file.
  - Any existing file will be backed up rather than overwritten.
* Downloads the OVPN file from PIA for appropriate region.
* Downloads appropriate certificate crt & pem.
* Verifies the OVPN configuration.
* Generates a sys-init file to start the seedbox deployment at boot.
* Invokes the seedbox startup process.
* Reports progress, along with the randam password if possible.



