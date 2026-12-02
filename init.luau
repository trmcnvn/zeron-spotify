-- Spotify: what plays on any of your Spotify Connect devices, in the title
-- bar, with its controls; a click opens the player (the cover, where it
-- plays, the devices to move it to) and, signed out, the sign-in.

local zeron = require("./zeron")("spotify")
local Spotify = require("./spotify")
local Button = require("@ds/button")
local TextField = require("@ds/text_field")
local EmptyState = require("@ds/empty_state")
local Slider = require("@ds/slider")
local Dialog = require("@ds/dialog")
local Glass = require("@ds/glass")
local Icon = require("@ds/icon")
local IconButton = require("@ds/icon_button")
local Menu = require("@ds/menu")
local island = require("@ds/island")

local spotify = Spotify(zeron)

local GLYPHS = {
	play = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M8 5.6v12.8a1 1 0 0 0 1.53.85l10.2-6.4a1 1 0 0 0 0-1.7L9.53 4.75A1 1 0 0 0 8 5.6z"/></svg>',
	pause = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect x="6" y="5" width="4.4" height="14" rx="1.2"/><rect x="13.6" y="5" width="4.4" height="14" rx="1.2"/></svg>',
	next = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M5 6.1v11.8a1 1 0 0 0 1.55.83L15 13.1V18a1 1 0 0 0 2 0V6a1 1 0 0 0-2 0v4.9L6.55 5.27A1 1 0 0 0 5 6.1z"/></svg>',
	previous = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M19 6.1v11.8a1 1 0 0 1-1.55.83L9 13.1V18a1 1 0 0 1-2 0V6a1 1 0 0 1 2 0v4.9l8.45-5.63A1 1 0 0 1 19 6.1z"/></svg>',
	like = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="none" stroke="#000" stroke-width="1.8" stroke-linejoin="round" d="M12 20.2 4.7 13a4.6 4.6 0 0 1 6.5-6.5l.8.8.8-.8A4.6 4.6 0 0 1 19.3 13z"/></svg>',
	liked = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M12 20.2 4.7 13a4.6 4.6 0 0 1 6.5-6.5l.8.8.8-.8A4.6 4.6 0 0 1 19.3 13z"/></svg>',
	note = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M19 3.9v11.6a2.6 2.6 0 1 1-1.6-2.4V8.2l-8 1.8v7.5a2.6 2.6 0 1 1-1.6-2.4V5.7a1 1 0 0 1 .78-.98l9.2-2A1 1 0 0 1 19 3.9z"/></svg>',
}

local function Glyph(name: string | () -> string, size: number, tint: (() -> string)?): Node
	return ui.svg {
		src = if type(name) == "function"
			then function(): string
				return "code:" .. GLYPHS[name()]
			end
			else "code:" .. GLYPHS[name],
		w = size,
		h = size,
		shrink = 0,
		tint = tint or "currentColor",
		aria_hidden = true,
	}
end

local function Cover(src: () -> string?, size: number, radius: string): Node
	return ui.div {
		w = size,
		h = size,
		shrink = 0,
		rounded = radius,
		overflow = "hidden",
		bg = "$hover",
		ui.show(function(): boolean
			return src() ~= nil
		end, function(): Node
			return ui.image { src = src :: any, w_full = true, h_full = true, fit = "cover", aria_hidden = true }
		end),
	}
end

local function clock(ms: number): string
	local s = math.floor(ms / 1000)
	return string.format("%d:%02d", s // 60, s % 60)
end

local function track(): any
	local p = spotify.playback:get()
	return if p then p.track else nil
end

local function playing_glyph(): string
	local p = spotify.playback:get()
	return if p and p.playing then "pause" else "play"
end

local function Problem(): Node
	return ui.show(function(): boolean
		return spotify.problem:get() ~= nil
	end, function(): Node
		return ui.text {
			function(): string
				return spotify.problem:get() or ""
			end,
			wrap = true,
			text_size = "$font.size.sm",
			color = "$danger",
		}
	end)
end

-- What was pasted, if it's the address Spotify sent the sign-in to.
local function answer(text: string): string?
	local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
	if string.find(trimmed, "accounts.spotify.com", 1, true) then
		return nil
	end
	if string.find(trimmed, "[?&]code=") or string.find(trimmed, "[?&]error=") then
		return trimmed
	end
	return nil
end

local connecting = ui.state("spotify.connecting", false)
local client_input = ui.state("spotify.client_input", "")
local pasted = ui.state("spotify.pasted", "")
-- The sign-in link, made once while the dialog is open, so the answer it
-- waits for is that link's.
local link = ui.state("spotify.link", nil :: string?)

local function Step(n: number, words: string): Node
	return ui.row {
		gap = "$space.2",
		ui.text { tostring(n), weight = "$font.weight.semibold", text_size = "$font.size.sm", color = "$text.tertiary", tabular = true },
		ui.text { words, wrap = true, grow = 1, min_w = 0, text_size = "$font.size.sm", color = "$text.secondary" },
	}
end

local function missing(): boolean
	return #client_input:get() < 16
end

local function copy_link()
	if not link:peek() then
		spotify.problem:set(nil)
		spotify.set_client_id(client_input:peek())
		link:set(spotify.authorize_url(client_input:peek()))
	end
	ui.clipboard.write(link:peek() :: string)
	zeron.toast("Sign-in link copied")
end

local function finish()
	spotify.finish(answer(pasted:peek()) :: string, function(ok: boolean)
		link:set(nil)
		if ok then
			connecting:set(false)
			zeron.toast("Spotify connected")
			spotify.refresh()
		end
	end)
end

-- Signed out: the dialog's steps, which stay while you're in the browser.
local function ConnectSteps(): Node
	client_input:set(spotify.client_id:peek())
	pasted:set("")
	link:set(nil)
	return ui.column {
		gap = "$space.4",
		ui.column {
			gap = "$space.2",
			Step(1, "In developer.spotify.com/dashboard, open your app (or create one using the Web API) and add this redirect URI:"),
			ui.text {
				spotify.REDIRECT,
				selectable = true,
				font = "$font.mono",
				text_size = "$font.size.sm",
				px = "$space.2",
				py = "$space.1",
				rounded = "$radius.sm",
				bg = "$hover",
			},
			TextField { value = client_input, label = "Its Client ID", placeholder = "32 characters", size = "sm", w_full = true },
		},
		ui.column {
			gap = "$space.2",
			Step(2, "Copy the sign-in link, open it in your browser and sign in."),
			Button { "Copy sign-in link", tone = "secondary", disabled = missing, on_click = copy_link },
		},
		ui.column {
			gap = "$space.2",
			Step(3, "The browser ends on a page that won't load. Copy its address and paste it here."),
			TextField {
				value = pasted,
				label = "Address",
				placeholder = spotify.REDIRECT .. "?code=…",
				size = "sm",
				w_full = true,
				error = function(): string?
					local text = pasted:get()
					if text == "" or answer(text) then
						return nil
					elseif string.find(text, "accounts.spotify.com", 1, true) then
						return "That's the sign-in link. Paste the address the browser ends on."
					end
					return "Paste the whole address, ending in ?code=…"
				end,
			},
		},
		Problem(),
	}
end

-- The sign-in tab: Spotify's page, its answer caught on the way back.
zeron.tab("sign-in", function(_tab: any): Node
	local attempt = ui.use_state(0)
	local outcome = ui.use_state(nil :: string?)

	local function Page(): Node
		attempt:get()
		local handled = false
		local function heard(e: any)
			if handled or type(e) ~= "table" or type(e.url) ~= "string" or not spotify.is_redirect(e.url) then
				return
			end
			handled = true
			spotify.finish(e.url, function(ok: boolean)
				outcome:set(if ok then "done" else "failed")
				if ok then
					spotify.refresh()
				end
			end)
		end
		return ui.webview {
			w_full = true,
			h_full = true,
			profile = "spotify",
			src = spotify.authorize_url(),
			on_navigate = heard,
			on_error = function(failed: string)
				heard({ url = failed })
			end,
		}
	end

	local function Outcome(): Node
		return ui.column {
			w_full = true,
			h_full = true,
			justify = "center",
			ui.show(function(): boolean
				return outcome:get() == "done"
			end, function(): Node
				return EmptyState { art = Glyph("note", 20), title = "Spotify is connected", body = "You can close this tab." }
			end, function(): Node
				return ui.column {
					items = "center",
					gap = "$space.3",
					EmptyState {
						art = Glyph("note", 20),
						title = "Sign-in didn't finish",
						action = {
							label = "Try again",
							on_click = function()
								spotify.problem:set(nil)
								outcome:set(nil)
								attempt:add()
							end,
						},
					},
					Problem(),
				}
			end),
		}
	end

	return ui.div {
		w_full = true,
		h_full = true,
		ui.show(function(): boolean
			return outcome:get() == nil
		end, Page, Outcome),
	}
end)

local function Like(): Node
	local function saved(): boolean
		local t, l = track(), spotify.liked:get()
		return t ~= nil and l ~= nil and l.uri == t.uri and l.saved
	end
	return IconButton.IconButton {
		label = "Like",
		size = "lg",
		on_click = function()
			if spotify.can_like() then
				spotify.toggle_like()
			else
				spotify.sign_out()
				spotify.problem:set("Sign in again so the plugin can like songs.")
				connecting:set(true)
			end
		end,
		Glyph(function(): string
			return if saved() then "liked" else "like"
		end, IconButton.glyph_size("lg"), function(): string
			return if saved() then "$accent" else "currentColor"
		end),
	}
end

local function Volume(): Node
	local volume = ui.use_state(0)
	ui.effect(function()
		local p = spotify.playback:get()
		local v = p and p.device and p.device.volume
		if type(v) == "number" and ui.now() - spotify.volume_touched > 2500 then
			volume:set(v)
		end
	end)
	return ui.show(function(): boolean
		local p = spotify.playback:get()
		return p and p.device and p.device.adjustable or false
	end, ui.row {
		items = "center",
		gap = "$space.2",
		color = "$text.secondary",
		Icon { name = "volume-loud", size = 16 },
		Slider { value = volume, min = 0, max = 100, step = 1, label = "Volume", grow = 1, on_change = spotify.set_volume },
	})
end

-- Where the track is, in thousandths of it, and a drag along it to seek.
local function Seek(): Node
	local at = ui.use_state(0)
	ui.effect(function()
		local t = track()
		local here = spotify.position()
		if t and t.duration > 0 and ui.now() - spotify.seek_touched > 1500 then
			at:set(math.floor(here / t.duration * 1000))
		end
	end)
	return Slider {
		value = at,
		min = 0,
		max = 1000,
		step = 1,
		label = "Position",
		w_full = true,
		on_change = function(v: number)
			local t = track()
			if t then
				spotify.seek(v / 1000 * t.duration)
			end
		end,
	}
end

local DEVICE_ICONS = { computer = "laptop", smartphone = "smartphone", tablet = "smartphone", tv = "monitor" }

local function Devices(): Node
	spotify.read_devices()
	return ui.show(function(): boolean
		return #spotify.devices:get() > 0
	end, function(): Node
		return Menu.Group {
			heading = "Play on",
			p = 0,
			ui.each(spotify.devices, function(d: any): Node
				return Menu.Row {
					icon = DEVICE_ICONS[string.lower(d.type or "")] or "volume-loud",
					label = d.name,
					checked = function(): boolean
						return d.is_active == true
					end,
					on_click = function()
						if not d.is_active then
							spotify.transfer(d.id)
						end
					end,
				}
			end),
		}
	end)
end

local function Player(): Node
	local function cover(): string?
		local t = track()
		return t and t.cover
	end
	local function is_item(): boolean
		local t = track()
		return t ~= nil and t.uri ~= nil
	end
	return ui.column {
		w = 340,
		gap = "$space.3",
		ui.show(function(): boolean
			return track() ~= nil
		end, function(): Node
			return ui.column {
				gap = "$space.3",
				Cover(cover, 340, "$radius.lg"),
				ui.row {
					items = "center",
					gap = "$space.2",
					ui.column {
						gap = 2,
						grow = 1,
						min_w = 0,
						ui.text {
							function(): string
								local t = track()
								return t and t.name or ""
							end,
							weight = "$font.weight.semibold",
							truncate = true,
						},
						ui.text {
							function(): string
								local t = track()
								if not t then
									return ""
								end
								return if t.album == "" then t.artists else `{t.artists} — {t.album}`
							end,
							text_size = "$font.size.sm",
							color = "$text.secondary",
							truncate = true,
						},
					},
					ui.show(is_item, Like),
				},
				ui.show(is_item, function(): Node
					return ui.column {
						gap = "$space.1",
						Seek(),
						ui.row {
							justify = "between",
							ui.text {
								function(): string
									return clock(spotify.position())
								end,
								text_size = "$font.size.xs",
								color = "$text.tertiary",
								tabular = true,
							},
							ui.text {
								function(): string
									local t = track()
									return clock(t and t.duration or 0)
								end,
								text_size = "$font.size.xs",
								color = "$text.tertiary",
								tabular = true,
							},
						},
					}
				end),
				ui.row {
					justify = "center",
					items = "center",
					gap = "$space.4",
					IconButton.IconButton { label = "Previous", size = "lg", on_click = spotify.previous, Glyph("previous", IconButton.glyph_size("lg")) },
					Button { label = "Play or pause", icon = true, shape = "pill", size = "lg", on_click = spotify.toggle, Glyph(playing_glyph, 20) },
					IconButton.IconButton { label = "Next", size = "lg", on_click = spotify.next, Glyph("next", IconButton.glyph_size("lg")) },
				},
				Volume(),
			}
		end, function(): Node
			return EmptyState {
				art = Glyph("note", 20),
				title = "Nothing playing",
				body = "Start Spotify on any of your devices, or pick one below to pick up where you left off.",
				size = "sm",
			}
		end),
		Devices(),
		ui.row {
			justify = "end",
			Button { "Sign out", tone = "ghost", size = "xs", on_click = spotify.sign_out },
		},
	}
end

local open = ui.state("spotify.open", false)

local function art(): string?
	local t = track()
	return t and t.art
end

-- (A string tooltip, in the theme's look as the bar's others are: the
-- face is made again as its words change.)
local function tip(): string
	local p = spotify.playback:get()
	if not spotify.signed_in() then
		return "Connect Spotify"
	elseif p and p.track then
		return `On {p.device.name or "a device"}`
	end
	return "Nothing playing on Spotify"
end

-- What plays and its controls, opening the player.
local function Pill(): Node
	local face = ui.presence(tip, function(words: string): Node
		return ui.button {
			label = "Spotify",
			tooltip = words,
			tooltip_placement = IconButton.placement("bottom"),
			h = "$zeron.icon_button.md",
			min_w = "$zeron.icon_button.md",
			px = 4,
			gap = 6,
			items = "center",
			justify = "center",
			rounded = "$zeron.icon_button.radius",
			bg = function(): string
				return if open:get() then "$zeron.bar.hover" else "#00000000"
			end,
			color = "$zeron.bar.ink",
			cursor = "pointer",
			hover = { bg = "$zeron.bar.hover" },
			active = { bg = "$zeron.bar.pressed" },
			on_click = function()
				if spotify.signed_in() then
					open:toggle()
				else
					connecting:set(true)
				end
			end,
			ui.show(function(): boolean
				return art() ~= nil
			end, function(): Node
				return Cover(art, 18, "$radius.sm")
			end, function(): Node
				return Glyph("note", 16)
			end),
			ui.show(function(): boolean
				return track() ~= nil
			end, function(): Node
				return ui.text {
					function(): string
						local t = track()
						return t and `{t.name} · {t.artists}` or ""
					end,
					text_size = "$font.size.sm",
					weight = "$font.weight.medium",
					truncate = true,
					max_w = 200,
					shrink = 0,
				}
			end),
		}
	end)

	return ui.row {
		items = "center",
		gap = "$zeron.island.gap",
		ui.popover(Glass.style({
			open = open,
			anchor = face,
			placement = { side = "bottom", align = "end", offset = 6 },
			autofocus = false,
			w = 372,
			build = Player,
		}, "menu")),
		ui.show(function(): boolean
			return track() ~= nil
		end, function(): Node
			return ui.row {
				items = "center",
				gap = "$zeron.island.gap",
				IconButton.IconButton {
					label = "Play or pause",
					tone = "bar",
					tooltip_side = "bottom",
					on_click = spotify.toggle,
					Glyph(playing_glyph, 16),
				},
				IconButton.IconButton {
					label = "Next",
					tone = "bar",
					tooltip_side = "bottom",
					on_click = spotify.next,
					Glyph("next", 16),
				},
			}
		end),
	}
end

-- Zeron floats buttons of its own beside the panel toggle, past the title
-- bar's actions row: Expand while the panel is open, Updates while there's
-- one to install. The open chats' strip keeps clear of them all (its end's
-- padding), and the actions row takes the pointer across its whole width.
-- So the pill stands at the strip's end, left of whichever show, and in the
-- actions row only when there's no strip. (Which build of the strip's place
-- stands now, 0 none: a build's cleanup can come after the next build, as
-- the plugin reloads.)
local in_tabs = ui.state("spotify.in_tabs", 0)

zeron.place {
	at = "#session-tabs-scroll",
	after = function(): Node
		local mine = ui.now()
		in_tabs:set(mine)
		ui.on_cleanup(function()
			if in_tabs:peek() == mine then
				in_tabs:set(0)
			end
		end)
		return ui.row { shrink = 0, items = "center", ml = island.metrics().group, Pill() }
	end,
}

zeron.place {
	at = "#titlebar-actions",
	before = function(): Node
		ui.every(1000, spotify.beat)
		spotify.beat()
		local panel = zeron.live("panel")
		ui.effect(function()
			if not spotify.signed_in() and open:peek() then
				open:set(false)
			end
		end)
		return ui.row {
			items = "center",
			Dialog.Dialog {
				open = connecting,
				title = "Connect Spotify",
				size = "md",
				dismissable = false,
				confirm = {
					label = "Finish",
					keep_open = true,
					disabled = function(): boolean
						return answer(pasted:get()) == nil
					end,
					on_click = finish,
				},
				aside = {
					label = "Sign in inside Zeron instead",
					on_click = function()
						local p = panel()
						if missing() or not p then
							zeron.toast(if missing() then "Add your app's Client ID first." else "Open a chat first: signing in inside Zeron uses its side panel.")
							return
						end
						spotify.set_client_id(client_input:peek())
						p.open_tab { kind = "sign-in", title = "Spotify sign-in", data = { key = "sign-in" } }
					end,
				},
				build = ConnectSteps,
			},
			ui.show(function(): boolean
				return in_tabs:get() == 0
			end, function(): Node
				-- (A group's gap off Zeron's controls: the bar's row puts a
				-- control's gap between them, the rest is ours.)
				local m = island.metrics()
				return ui.row { mr = m.group - m.gap, Pill() }
			end),
		}
	end,
}
