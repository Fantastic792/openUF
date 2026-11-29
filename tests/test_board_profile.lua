-- tools/board_profile.lua: the check the board-profile workflow runs on an issue
-- before it opens a pull request. The issue is untrusted input.
OPENUF_TEST_MODE = true
local bp = dofile("tools/board_profile.lua")
local probe = dofile("openuf/hook/probe.lua")
probe._modelmap_dir = "openuf/modelmap"

local MM, UF = "openuf/modelmap", "openuf/ufmodel"

-- What GitHub sends for the issue form: headings, CRLF, the textarea as a fence.
local function body(text)
	return "### Board name\r\n\r\nacme,ap-1\r\n\r\n### Profile file\r\n\r\n```lua\r\n"
		.. text:gsub("\n", "\r\n") .. "```\r\n\r\n### Privacy\r\n\r\n- [X] no secrets\r\n"
end

-- An exported profile for a board no shipped map claims.
local function fresh(board)
	local dev = dofile("openuf/modelmap/jiorouter-ax6000-jidu6101.lua")
	dev.openwrt_boards = {board or "acme,ap-1"}
	return (probe.export_modelmap(dev))
end

return {
	{
		name = "board_profile: an exported profile for a new board passes, CRLF and all",
		fn = function()
			local v, detail, text = bp.check(body(fresh()), MM, UF)
			assert_eq(v, "ok", "verdict: " .. tostring(detail))
			assert_eq(detail, "acme-ap-1 acme,ap-1", "file name and board")
			assert_eq(text, fresh(), "the file is committed byte for byte, LF endings")
		end
	},
	{
		name = "board_profile: a board that already ships a profile is 'exists', not a second map",
		fn = function()
			local v, detail = bp.check(body(fresh("jiorouter,ax6000-jidu6101")), MM, UF)
			assert_eq(v, "exists", "verdict")
			assert_eq(detail, "jiorouter-ax6000-jidu6101", "names the shipped map")
		end
	},
	{
		name = "board_profile: the file runs with no globals and a bounded budget",
		fn = function()
			local hdr = "-- " .. bp.MARK .. "\n"
			local v, detail = bp.check(body(hdr .. "os.execute('id')\nreturn {}\n"), MM, UF)
			assert_eq(v, "refused", "no os")
			assert_contains(detail, "did not run", "says why")
			v, detail = bp.check(body(hdr .. "while true do end\n"), MM, UF)
			assert_eq(v, "refused", "an endless loop is stopped")
			assert_contains(detail, "too long", "says why")
			v = bp.check(body(hdr .. "return io\n"), MM, UF)
			assert_eq(v, "refused", "no io either")
		end
	},
	{
		name = "board_profile: refuses addresses, files openUF did not export, and bad board names",
		fn = function()
			local v, detail = bp.check(body(fresh() .. "-- 192.0.2.1\n"), MM, UF)
			assert_eq(v, "refused", "IP")
			assert_contains(detail, "address", "says why")
			v = bp.check(body(fresh() .. "-- 00:00:5e:00:53:01\n"), MM, UF)
			assert_eq(v, "refused", "MAC")
			v, detail = bp.check(body("local dev = {}\nreturn dev\n"), MM, UF)
			assert_eq(v, "refused", "hand-written file without the export header")
			assert_contains(detail, "exported", "says how to get one")
			v = bp.check(body(fresh("acme,ap-1; rm -rf /")), MM, UF)
			assert_eq(v, "refused", "a board name with shell characters")
			v = bp.check("no fence here", MM, UF)
			assert_eq(v, "refused", "no profile block")
		end
	},
	{
		name = "board_profile: a profile that fails openUF's own checks is refused",
		fn = function()
			local text = fresh():gsub('lan_cpueth\t= "[^"]*"', 'lan_cpueth\t= ""')
			local v, detail = bp.check(body(text), MM, UF)
			assert_eq(v, "refused", "verdict")
			assert_contains(detail, "lan_cpueth", "names the field")
			text = fresh():gsub('ufmodel\t\t= "u6iw"', 'ufmodel\t\t= "nope"')
			v = bp.check(body(text), MM, UF)
			assert_eq(v, "refused", "unknown identity")
		end
	},
	{
		name = "probe: share_url() fills the issue form, and export offers none for a claimed board",
		fn = function()
			local url = probe.share_url("a b&c\n", "acme,ap-1")
			assert_contains(url, "https://github.com/" .. probe.REPO .. "/issues/new?template=board-profile.yml", "the form")
			assert_contains(url, "&board=acme%2Cap-1", "board, encoded")
			assert_contains(url, "&profile=a%20b%26c%0A", "file, encoded")
			assert_eq(probe.claimed_by("jiorouter,ax6000-jidu6101"), "jiorouter-ax6000-jidu6101", "a shipped board")
			assert_nil(probe.claimed_by("acme,ap-1"), "a new board")
			assert_nil(probe.claimed_by(nil), "no board")
		end
	},
}
