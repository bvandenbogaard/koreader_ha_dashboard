#!/bin/sh
echo "Running luacheck..."
luacheck .
echo "Running busted..."
busted -c -l luacov spec
echo "Generating luacov report..."
luacov