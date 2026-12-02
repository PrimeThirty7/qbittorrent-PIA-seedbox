# Only the basics are here for now.

This script has been written for Debian or Ubuntu based virtual hosts running on an Unraid server. It uses the excellent https://github.com/binhex/arch-qbittorrentvpn and aims to simplify deployement including PIA VPN access.

## Requirements
As this is a fairly specific tool, it does make some assumptions and has specific requirements.

* Host target system is Unraid running a VM based on Debian or Ubuntu.
* A Virtiofs share is exposed to the VM named "Unraid".
* VPN provider is PIA, and script will prompt for Userid and Password.

## Deployment
The main deploy-seedbox.sh when executed by root or sudo will proceed through the following tasks.
The following requirementsThis script has been written for Debian or Ubuntu based virtual hosts running on an Unraid server.

It expects a virtiofs share with the name "Unraid" mapped to a location of your choice.

* It uses apt extensively to install packages etc for example.
* Debian or Ubuntu based deployments.
* The script needs to be executed by root directly, or via sudo.
