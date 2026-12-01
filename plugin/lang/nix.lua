-- snippets

local ls = require 'luasnip'
local s, i = ls.s, ls.insert_node
local fmt = require 'luasnip.extras.fmt'.fmt

ls.filetype_extend('nix', { 'sh', 'bash' })


ls.add_snippets("nix", {
	s("nix", fmt([[
	#!/usr/bin/env nix-shell
	#!nix-shell -i bash -p

	set -o errexit
	set -o nounset
	set -o pipefail]], {}))
})
