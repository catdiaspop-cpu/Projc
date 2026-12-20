#!/usr/bin/env bash
# Совместимость: вся логика теперь в server/bootstrap.sh
exec bash "$(dirname "$0")/../../server/bootstrap.sh"
