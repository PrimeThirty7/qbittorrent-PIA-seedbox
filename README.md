# qbittorrent-PIA-seedbox Deployement Script

The main script deploy-seedbox.sh has been written for Debian or Ubuntu based virtual hosts running on an Unraid server. It uses the excellent https://github.com/binhex/arch-qbittorrentvpn and aims to simplify deployement including PIA VPN access. Using a dedicated VM rather than docker provides an easy approach to avoid configuration clashes between multiple docker images, all be it with slightly higher overhead.

A few other supporting scripts are included to address specific tasks if required.
* qbt-admin-password.sh - will report the last random password generated for the admin user of the Qbittorrent GUI.  Ocassionally the deployement script has taken a bit longer than expected to report this password to the user. This is because the password isn't output until after the total deployment and connection to the VPN provider has been completed. This usually completes without issue in the 300 seconds max time the script will wait. Of course, as soon as the password is available it should be changed to one of your choice.
* configure-qbittorrent.sh - will apply configuration from a provided json file through the web API. An example json file is provided, but the individual options are not discussed further here.
* report-qbittorrent.sh - will report the API settings as they are configured now, this can be useful in finding the parameter you wish to ammend.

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
* Reports progress, along with the random password if possible.



