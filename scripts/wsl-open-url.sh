#!/bin/sh
# kubelogin --browser-command runs a single executable with the URL as its only argument
exec rundll32.exe url.dll,FileProtocolHandler "$1"
