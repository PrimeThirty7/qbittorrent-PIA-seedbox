#!/bin/bash
echo
echo "This script will report the most recent temporary password"
echo "created for the admin user of the qbittorentvpn GUI."
echo
echo "Please reset the password when you have logged into the GUI."
echo

grep -A2 'WebUI administrator username' /home/qbt/seedbox/config/supervisord.log | tail -n 3
echo

echo "If the password could be determined it should be above." 
echo
