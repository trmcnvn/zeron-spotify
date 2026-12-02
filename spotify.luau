-- Spotify's Web API for this plugin: sign-in (Authorization Code with
-- PKCE, the redirect caught on its way to a loopback address that nothing
-- serves), tokens kept and refreshed, and the player: what plays on any of
-- the account's Spotify Connect devices, and its controls.

local pkce = require("./pkce")

local ACCOUNTS = "https://accounts.spotify.com"
local API = "https://api.spotify.com/v1"
local REDIRECT = "http://127.0.0.1:43117/callback"
local SCOPES = "user-read-playback-state user-modify-playback-state user-read-currently-playing user-library-read user-library-modify"
local FORM = { ["Content-Type"] = "application/x-www-form-urlencoded" }

local DJ = "spotify:playlist:37i9dQZF1EYkqdzj48dyYq"

local PLAYING_EVERY = 3
local IDLE_EVERY = 10

local function encode(value: string): string
	return (string.gsub(value, "[^%w%-%._~]", function(c: string): string
		return string.format("%%%02X", string.byte(c))
	end))
end

local function decode(value: string): string
	local spaced = string.gsub(value, "+", " ")
	return (string.gsub(spaced, "%%(%x%x)", function(hex: string): string
		return string.char(tonumber(hex, 16) :: number)
	end))
end

local function form(fields: { [string]: string }): string
	local parts = {}
	for k, v in fields do
		table.insert(parts, `{encode(k)}={encode(v)}`)
	end
	table.sort(parts)
	return table.concat(parts, "&")
end

local function query_of(url: string): { [string]: string }
	local out = {}
	local q = string.match(url, "%?([^#]*)")
	if q then
		for k, v in string.gmatch(q, "([^&=]+)=([^&]*)") do
			out[decode(k)] = decode(v)
		end
	end
	return out
end

local function image(images: any, smallest: boolean): string?
	if type(images) ~= "table" or #images == 0 then
		return nil
	end
	local best = images[1]
	for _, img in images do
		local w = img.width or 0
		if smallest and w >= 64 and w < (best.width or math.huge) then
			best = img
		elseif not smallest and w > (best.width or 0) then
			best = img
		end
	end
	return best.url
end

local function track_of(item: any): any
	if type(item) ~= "table" then
		return nil
	end
	local artists = {}
	local album, images
	if item.type == "episode" then
		local show = item.show or {}
		table.insert(artists, show.name or "")
		album = show.name
		images = item.images or show.images
	else
		for _, a in item.artists or {} do
			table.insert(artists, a.name)
		end
		album = item.album and item.album.name
		images = item.album and item.album.images
	end
	return {
		id = item.id or item.uri or item.name,
		uri = item.uri,
		name = item.name or "",
		artists = table.concat(artists, ", "),
		album = album or "",
		duration = item.duration_ms or 0,
		art = image(images, true),
		cover = image(images, false),
		url = item.external_urls and item.external_urls.spotify,
	}
end

return function(zeron: any)
	local M = {}

	M.REDIRECT = REDIRECT

	local client_id = zeron.store("client_id", "")
	local auth = zeron.store("auth", nil :: any)

	-- What plays: nil until first read, false when nothing does.
	local playback = ui.state("spotify.playback", nil :: any)
	local devices = ui.state("spotify.devices", {} :: any)
	local problem = ui.state("spotify.problem", nil :: string?)
	-- Whether what plays is in the library: { uri, saved }.
	local liked = ui.state("spotify.liked", nil :: any)
	local tick = ui.state("spotify.tick", 0)

	-- The access token this run holds: the store's is written as a host
	-- action, so a read right after a write may not see it yet.
	local held: any = nil
	local refreshing: any = nil
	local pending: any = nil
	local quiet_until = 0
	local next_poll = 0
	local polling = false

	M.playback = playback
	M.devices = devices
	M.problem = problem
	M.liked = liked
	M.client_id = client_id

	function M.signed_in(): boolean
		local a = auth:get()
		return type(a) == "table" and type(a.refresh) == "string"
	end

	-- Whether the sign-in allows liking (sign-ins before it was asked don't).
	function M.can_like(): boolean
		local a = auth:get()
		return type(a) == "table" and type(a.scope) == "string" and string.find(a.scope, "user-library-modify", 1, true) ~= nil
	end

	function M.set_client_id(id: string)
		client_id:set((string.gsub(id, "%s", "")))
	end

	local function keep(json: any)
		local was = held or auth:peek() or {}
		held = {
			access = json.access_token,
			expires = os.time() + (tonumber(json.expires_in) or 3600),
			refresh = json.refresh_token or was.refresh,
			scope = json.scope or was.scope,
		}
		auth:set(held)
	end

	function M.sign_out()
		held = nil
		auth:set(nil)
		playback:set(nil)
		devices:set({})
	end

	-- The address to sign in at, a new verifier kept for its answer.
	function M.authorize_url(id: string?): string
		local verifier, state = pkce.random(64), pkce.random(24)
		pending = { verifier = verifier, state = state }
		problem:set(nil)
		return `{ACCOUNTS}/authorize?` .. form({
			response_type = "code",
			client_id = id or client_id:peek(),
			scope = SCOPES,
			redirect_uri = REDIRECT,
			code_challenge_method = "S256",
			code_challenge = pkce.challenge(verifier),
			state = state,
		})
	end

	function M.is_redirect(url: string): boolean
		return string.sub(url, 1, #REDIRECT) == REDIRECT
	end

	-- The address Spotify sent the sign-in to: its code traded for tokens.
	-- `done(ok)` once it's known.
	function M.finish(url: string, done: (ok: boolean) -> ())
		local asked = pending
		pending = nil
		local q = query_of(url)
		if not asked then
			problem:set("That sign-in link has expired. Start again.")
			done(false)
			return
		end
		if q.error or not q.code then
			problem:set(if q.error == "access_denied" then "Sign-in was cancelled." else `Spotify said: {q.error or "no code"}`)
			done(false)
			return
		end
		if q.state ~= asked.state then
			problem:set("That sign-in answer wasn't for this request. Try again.")
			done(false)
			return
		end
		ui.fetch(`{ACCOUNTS}/api/token`, {
			method = "POST",
			headers = FORM,
			body = form({
				grant_type = "authorization_code",
				code = q.code,
				redirect_uri = REDIRECT,
				client_id = client_id:peek(),
				code_verifier = asked.verifier,
			}),
		}):after(function(r: any)
			if r.ok and type(r.json) == "table" and r.json.access_token then
				keep(r.json)
				next_poll = 0
				done(true)
			else
				local why = type(r.json) == "table" and (r.json.error_description or r.json.error) or r.status
				problem:set(`Spotify refused the sign-in: {why}`)
				done(false)
			end
		end, function(err: any)
			problem:set(`Couldn't reach Spotify: {err}`)
			done(false)
		end)
	end

	-- Inside a task: a token good for a minute more, refreshed when it
	-- isn't; nil once signed out.
	local function token(): string?
		local a = held or auth:peek()
		if type(a) ~= "table" or type(a.refresh) ~= "string" then
			return nil
		end
		held = a
		if a.access and a.expires - os.time() > 60 then
			return a.access
		end
		if not refreshing then
			refreshing = ui.fetch(`{ACCOUNTS}/api/token`, {
				method = "POST",
				headers = FORM,
				body = form({ grant_type = "refresh_token", refresh_token = a.refresh, client_id = client_id:peek() }),
			})
		end
		local asked = refreshing
		local ok, r = pcall(function()
			return asked:await()
		end)
		if refreshing == asked then
			refreshing = nil
		end
		if not ok then
			return nil
		end
		if r.ok and type(r.json) == "table" and r.json.access_token then
			if held == a then
				keep(r.json)
			end
			return held.access
		end
		if r.status == 400 or r.status == 401 then
			M.sign_out()
			problem:set("Spotify signed this plugin out. Sign in again.")
		end
		return nil
	end

	-- Inside a task: a call to the Web API, its response or nil.
	local function call(method: string, path: string, body: any?): any
		if os.time() < quiet_until then
			return nil
		end
		for attempt = 1, 2 do
			local t = token()
			if not t then
				return nil
			end
			local ok, r = pcall(function()
				return ui.fetch(API .. path, {
					method = method,
					headers = { Authorization = `Bearer {t}` },
					body = body,
				}):await()
			end)
			if not ok then
				return nil
			end
			if r.status == 401 and attempt == 1 then
				held = { refresh = held.refresh, access = nil, expires = 0 }
			elseif r.status == 429 then
				quiet_until = os.time() + (tonumber(r.headers["retry-after"]) or 10)
				return r
			else
				return r
			end
		end
		return nil
	end

	local function read_playback()
		local r = call("GET", "/me/player?additional_types=episode")
		if not r then
			return
		end
		if r.status == 204 or (r.ok and r.json == nil) then
			playback:set(false)
			return
		end
		if not r.ok or type(r.json) ~= "table" then
			return
		end
		local j = r.json
		local track = track_of(j.item)
		if not track and type(j.context) == "table" and j.context.uri == DJ then
			track = { name = "DJ", artists = "Spotify", album = "", duration = 0 }
		end
		local device = j.device or {}
		playback:set({
			playing = j.is_playing == true,
			progress = j.progress_ms or 0,
			at = ui.now(),
			track = track,
			device = {
				id = device.id,
				name = device.name,
				type = device.type,
				volume = device.volume_percent,
				adjustable = device.supports_volume ~= false and device.volume_percent ~= nil,
			},
			shuffle = j.shuffle_state == true,
			repeating = j.repeat_state,
		})
		local known = liked:peek()
		if track and track.uri and M.can_like() and (not known or known.uri ~= track.uri) then
			local c = call("GET", "/me/library/contains?uris=" .. encode(track.uri))
			if c and c.ok and type(c.json) == "table" then
				liked:set({ uri = track.uri, saved = c.json[1] == true })
			end
		end
	end

	function M.refresh()
		if polling then
			return
		end
		polling = true
		ui.task(function()
			pcall(read_playback)
			polling = false
			local p = playback:peek()
			next_poll = os.time() + (if p and p.playing then PLAYING_EVERY else IDLE_EVERY)
		end)
	end

	-- Once a second while a node that drives it shows: the clock the
	-- progress follows, and a read when one is due and the window shows.
	function M.beat()
		tick:add()
		if not M.signed_in() or not zeron.window(true).shown then
			return
		end
		if os.time() >= next_poll then
			M.refresh()
		end
	end

	-- Where the track is now, in ms, following the clock.
	function M.position(): number
		tick:get()
		local p = playback:get()
		if not p or not p.track then
			return 0
		end
		local at = p.progress + (if p.playing then ui.now() - p.at else 0)
		return math.clamp(at, 0, p.track.duration)
	end

	local function act(method: string, path: string, body: any?, settle: number?)
		ui.task(function()
			local r = call(method, path, body)
			if r and r.status == 403 then
				zeron.toast("Spotify refused that: controls need Premium, or this device doesn't allow it.")
			elseif r and r.status == 404 then
				zeron.toast("No Spotify device is active. Start playing on one first.")
			end
			ui.after(settle or 600, M.refresh)
		end)
	end

	function M.toggle()
		local p = playback:peek()
		if not p then
			return
		end
		playback:patch({ playing = not p.playing, progress = M.position(), at = ui.now() })
		act("PUT", if p.playing then "/me/player/pause" else "/me/player/play")
	end

	function M.next()
		act("POST", "/me/player/next")
	end

	function M.previous()
		act("POST", "/me/player/previous")
	end

	function M.toggle_like()
		local p = playback:peek()
		local uri = p and p.track and p.track.uri
		local known = liked:peek()
		if not uri or not known or known.uri ~= uri then
			return
		end
		liked:set({ uri = uri, saved = not known.saved })
		ui.task(function()
			local r = call(if known.saved then "DELETE" else "PUT", "/me/library?uris=" .. encode(uri))
			if not r or not r.ok then
				liked:set(known)
				zeron.toast(if known.saved then "Couldn't remove it from your library." else "Couldn't add it to your library.")
			end
		end)
	end

	-- A drag seeks once it rests.
	local seek_serial = 0
	M.seek_touched = 0

	function M.seek(ms: number)
		seek_serial += 1
		local mine = seek_serial
		M.seek_touched = ui.now()
		ui.after(300, function()
			if mine ~= seek_serial then
				return
			end
			if playback:peek() then
				playback:patch({ progress = ms, at = ui.now() })
			end
			act("PUT", `/me/player/seek?position_ms={math.floor(ms)}`)
		end)
	end

	-- A drag sends its latest volume, one request at a time.
	local volume_wanted: number? = nil
	local volume_sending = false
	M.volume_touched = 0

	function M.set_volume(v: number)
		volume_wanted = math.floor(v + 0.5)
		M.volume_touched = ui.now()
		if volume_sending then
			return
		end
		volume_sending = true
		ui.after(200, function()
			ui.task(function()
				while volume_wanted do
					local wanted = volume_wanted
					volume_wanted = nil
					local r = call("PUT", `/me/player/volume?volume_percent={wanted}`)
					if r and r.status == 403 then
						zeron.toast("This device doesn't let Spotify change its volume.")
					end
				end
				volume_sending = false
			end)
		end)
	end

	function M.read_devices()
		ui.task(function()
			local r = call("GET", "/me/player/devices")
			if r and r.ok and type(r.json) == "table" then
				devices:set(r.json.devices or {})
			end
		end)
	end

	function M.transfer(id: string)
		act("PUT", "/me/player", { device_ids = { id }, play = true }, 1200)
	end

	return M
end
