#!/bin/sh
apt-get install lua5.1 liblua5.1-dev luarocks
luarocks install busted
luarocks install luassert
luarocks install luacheck
luarocks install luacov