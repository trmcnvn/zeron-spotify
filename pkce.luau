--!strict
-- PKCE (RFC 7636) for Spotify's sign-in: a random verifier and its S256
-- challenge. Luau has no hashing of its own, so SHA-256 (FIPS 180-4) is
-- here.

local band, bnot, bxor, rrotate, rshift = bit32.band, bit32.bnot, bit32.bxor, bit32.rrotate, bit32.rshift
local WORD = 4294967296

local K = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function sha256(message: string): string
	local length = #message
	local bits = length * 8
	local tail = { "\128", string.rep("\0", (55 - length) % 64) }
	for i = 7, 0, -1 do
		table.insert(tail, string.char(math.floor(bits / 2 ^ (8 * i)) % 256))
	end
	message ..= table.concat(tail)

	local h = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
	local w = table.create(64, 0)
	for block = 1, #message, 64 do
		for t = 1, 16 do
			local a, b, c, d = string.byte(message, block + (t - 1) * 4, block + (t - 1) * 4 + 3)
			w[t] = ((a * 256 + b) * 256 + c) * 256 + d
		end
		for t = 17, 64 do
			local x, y = w[t - 15], w[t - 2]
			local s0 = bxor(rrotate(x, 7), rrotate(x, 18), rshift(x, 3))
			local s1 = bxor(rrotate(y, 17), rrotate(y, 19), rshift(y, 10))
			w[t] = (w[t - 16] + s0 + w[t - 7] + s1) % WORD
		end
		local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
		for t = 1, 64 do
			local s1 = bxor(rrotate(e, 6), rrotate(e, 11), rrotate(e, 25))
			local ch = bxor(band(e, f), band(bnot(e), g))
			local t1 = (hh + s1 + ch + K[t] + w[t]) % WORD
			local s0 = bxor(rrotate(a, 2), rrotate(a, 13), rrotate(a, 22))
			local maj = bxor(band(a, b), band(a, c), band(b, c))
			local t2 = (s0 + maj) % WORD
			hh, g, f, e, d, c, b, a = g, f, e, (d + t1) % WORD, c, b, a, (t1 + t2) % WORD
		end
		h[1], h[2], h[3], h[4] = (h[1] + a) % WORD, (h[2] + b) % WORD, (h[3] + c) % WORD, (h[4] + d) % WORD
		h[5], h[6], h[7], h[8] = (h[5] + e) % WORD, (h[6] + f) % WORD, (h[7] + g) % WORD, (h[8] + hh) % WORD
	end

	local out = table.create(8, "")
	for i, v in h do
		out[i] = string.char(math.floor(v / 16777216) % 256, math.floor(v / 65536) % 256, math.floor(v / 256) % 256, v % 256)
	end
	return table.concat(out)
end

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

local function base64url(bytes: string): string
	local out = {}
	for i = 1, #bytes, 3 do
		local a, b, c = string.byte(bytes, i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local chars = 2 + (if b then 1 else 0) + (if c then 1 else 0)
		for j = 1, chars do
			local index = math.floor(n / 2 ^ (6 * (4 - j))) % 64
			table.insert(out, string.sub(ALPHABET, index + 1, index + 1))
		end
	end
	return table.concat(out)
end

local seeded = false

local function random(length: number): string
	if not seeded then
		math.randomseed(os.time() * 1000 + math.floor(ui.now()) % 1000000)
		seeded = true
	end
	local out = table.create(length, "")
	for i = 1, length do
		local index = math.random(1, 64)
		out[i] = string.sub(ALPHABET, index, index)
	end
	return table.concat(out)
end

return {
	sha256 = sha256,
	base64url = base64url,
	random = random,
	challenge = function(verifier: string): string
		return base64url(sha256(verifier))
	end,
}
