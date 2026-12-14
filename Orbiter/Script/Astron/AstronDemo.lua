-- AstronDemo.lua  -  Astron Space Lab 1-minute visitor demo for Orbiter 2024
--
-- Started by the scenario line "Script Astron/AstronDemo"
-- (file lives in  Orbiter\Script\Astron\AstronDemo.lua).
--
-- HOW BUTTONS REACH THIS SCRIPT
-- A scenario script cannot read the keyboard directly: Orbiter only sends
-- key callbacks to Lua *vessels* (ScriptVessel), not to scenario scripts.
-- So the Teensy taps a key that switches on one of the ship's nav modes,
-- and this script watches for that mode, switches it straight off again
-- and treats it as a button press:
--
--     [   (prograde nav mode)     -> GO     (phase 2: fly to the Moon)
--     ]   (retrograde nav mode)   -> LAND   (phase 3: land on the Moon)
--     ;   (orbit-normal nav mode) -> RESET  (back to phase 1, next visitor)
--
-- These are Orbiter's default keys (User Manual 7.1). Each one is a single
-- tap, so it works with the latching panel buttons: one tap per change.
--
-- SECOND CHANNEL (no keyboard focus needed): console\astron_server.py writes
--   Astron_io\cmd.txt   lines "<seq> GO|LAND|RESET"  (from the touch panel /
--                       operator page; seq always increases)
--   Astron_io\cam.txt   "x y z" look-right, look-up, zoom-out, each -1..1
-- and this script writes Astron_io\status.json for the operator page.
-- Paths are relative to the Orbiter folder.
--
-- STATUS: phase 1 and RESET are implemented. GO and LAND only show a
-- placeholder message until phases 2 and 3 are built.

------------------------------------------------------------------------
-- Settings (safe to tune)
------------------------------------------------------------------------
-- 15 Mar 2027 04:30 UTC = 12:30 in Hong Kong. Chosen with the ASTRON_SCAN
-- geometry scan (20 Nov): Sun 64 deg up; Moon 9 deg up, 26 deg left of the
-- flight path (in view); Hong Kong 32 deg below the horizon, almost straight ahead.
local MJD0         = 61479.18745
local SHIP         = 'Astron-DG'
local STATION      = 'ISS'

local LAT, LNG     = 22.0, 107.0  -- deg; over Guangxi (Southern China), 865 km west of Hong Kong
local ALT          = 410e3        -- m above mean radius (ISS altitude)
local HEADING      = 90           -- deg; 90 = flying east, Moon ahead-left
local ISS_AHEAD    = 250          -- m in front of the ship
local ISS_UP       = 20           -- m above the ship

-- External camera: distance in units of the ship's size, angles in rad.
-- Tune these on the PC: move the camera with Ctrl+arrows / PgUp / PgDn,
-- then copy what looks good here.
local CAM_RELDIST  = 4.0
local CAM_PHI      = 0.0
local CAM_THT      = -0.17        -- NEGATIVE = camera above the ship looking down (PC test 20 Nov)
local CAM_FOV      = 56           -- deg, full vertical field of view (Moon at the top, Hong Kong lower part)

local IDLE_REPLACE = 180   -- s in phase 1 before quietly moving back over China
local COOLDOWN     = 1.5   -- s; ignore repeat presses inside this window
local KIOSK        = true  -- hide Orbiter's info blocks and menu bar
local DEBUG        = false -- blue readout ON THE TV (the operator page shows the same)

local IO_DIR       = 'Astron_io/'
local IO_PERIOD    = 0.05  -- s between reads of cmd.txt / cam.txt
local STATUS_PERIOD = 0.25 -- s between writes of status.json
local CAM_RATE     = 0.9   -- rad/s camera turn at full touch deflection
local ZOOM_RATE    = 0.9   -- 1/s camera distance change at full deflection
local CAM_DIST_MIN, CAM_DIST_MAX = 1.5, 40

------------------------------------------------------------------------
-- Small vector helpers (Orbiter vectors are plain {x=,y=,z=} tables)
------------------------------------------------------------------------
local function V(x, y, z) return {x = x, y = y, z = z} end
local function add(a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end
local function sub(a, b) return V(a.x - b.x, a.y - b.y, a.z - b.z) end
local function scl(a, s) return V(a.x * s, a.y * s, a.z * s) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b)
	return V(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
end
local function unit(a) return scl(a, 1 / math.sqrt(dot(a, a))) end

------------------------------------------------------------------------
-- Handles
------------------------------------------------------------------------
local hEarth = oapi.get_objhandle('Earth')
local hMoon  = oapi.get_objhandle('Moon')
local hSun   = oapi.get_objhandle('Sun')
local ship   = vessel.get_interface(SHIP)
local iss    = vessel.get_interface(STATION)
local hShip  = ship:get_handle()

local note = oapi.create_annotation()
-- top-right: the left/top area is where the Moon and the ISS appear
note:set_pos(0.62, 0.04, 0.995, 0.45)
note:set_colour({r = 1, g = 0.85, b = 0.3})
note:set_size(1.0)

------------------------------------------------------------------------
-- Big on-screen labels (the built-in markers are too small for a TV).
-- Each label is an annotation moved every frame to the object's screen
-- position. "+" sits on the object, the name to its right.
------------------------------------------------------------------------
local LABEL_SIZE = 1.0
local LABEL_LINE = 0.032 * LABEL_SIZE     -- line height as a fraction of screen height (measured: 0.038 at size 1.2)
-- style: 'mark'   "+ NAME" with the + on the point (places on the ground)
--        'side'   "< NAME" just right of the object (small objects: the
--                 Moon is ~10 px here and a + would cover it)
--        'center' NAME centred on the point (regions)
--        'above'  NAME centred above the object (big objects), dy = gap
local LABELS = {
	{text = 'HONG KONG',      lat = 22.28, lng = 114.17, style = 'mark',   missions = {[1] = true}},
	-- must be further ahead than Hong Kong to be in view (eastern Guangdong)
	{text = 'SOUTHERN CHINA', lat = 24.5,  lng = 116.0,  style = 'center', missions = {[1] = true}},
	{text = 'MOON',           body = 'Moon',             style = 'side',   missions = {[1] = true, [2] = true}},
	{text = 'EARTH',          body = 'Earth',            style = 'side',   missions = {[2] = true, [3] = true}},
	{text = 'APOLLO 11 SITE', lat = 0.674, lng = 23.473, ref = 'Moon', style = 'mark', missions = {[2] = true, [3] = true},
	 near_moon = true},                                            -- only once at the Moon (else it overlaps MOON)
	{text = 'ISS',            vessel = 'ISS',            style = 'above', dy = 0.08, missions = {[1] = true}},
}
-- the planets (replace the small built-in markers, which also put a label on our own ship)
local ALL = {[1] = true, [2] = true, [3] = true}
for _, name in ipairs({'Sun', 'Mercury', 'Venus', 'Mars', 'Jupiter', 'Saturn', 'Uranus', 'Neptune'}) do
	LABELS[#LABELS + 1] = {text = string.upper(name), body = name, style = 'side', missions = ALL}
end
for _, L in ipairs(LABELS) do
	L.note = oapi.create_annotation()
	L.note:set_colour({r = 0.75, g = 0.95, b = 1})
	L.note:set_size(LABEL_SIZE)
	L.note:set_text('')
	L.shown = false
end

local dbg = nil
if DEBUG then
	dbg = oapi.create_annotation()
	dbg:set_pos(0.02, 0.70, 0.70, 0.98)
	dbg:set_colour({r = 0.5, g = 0.8, b = 1})
	dbg:set_size(0.7)
end

------------------------------------------------------------------------
-- Placement: put a vessel in a circular orbit at lat/lng/alt over Earth,
-- moving along `heading`, level with the horizon, not rotating.
------------------------------------------------------------------------
local function surf(lat, lng, rad)
	return oapi.equ_to_global(hEarth, {lng = lng * RAD, lat = lat * RAD, rad = rad})
end

------------------------------------------------------------------------
-- ATTITUDE: Orbiter 2024 (tested on the PC 20 Nov): a script cannot change a
-- vessel's attitude or spin. set_rotationmatrix fails, set_globalorientation,
-- the arot of defset_status and set_angvel all last ONE frame, then reset.
-- Position/velocity via defset_status do stick. So the attitude comes from
-- the scenario's AROT (tools\calc_arot.lua) and stays fixed in space; every
-- reset goes back to the same date and position, where that AROT is right.
------------------------------------------------------------------------
local function place(v, lat, lng, alt, heading, fwd_offset, up_offset)
	local r     = oapi.get_size(hEarth) + alt
	local pE    = oapi.get_globalpos(hEarth)
	local p     = surf(lat, lng, r)
	local up    = unit(sub(p, pE))
	local east  = unit(sub(surf(lat, lng + 0.001, r), p))
	local north = unit(sub(surf(lat + 0.001, lng, r), p))
	local h     = heading * RAD
	local fwd   = add(scl(north, math.cos(h)), scl(east, math.sin(h)))
	fwd = unit(sub(fwd, scl(up, dot(fwd, up))))       -- exactly horizontal

	-- optional offset (used to put the ISS ahead of / above the ship)
	if fwd_offset or up_offset then
		p  = add(p, add(scl(fwd, fwd_offset or 0), scl(up, up_offset or 0)))
		r  = math.sqrt(dot(sub(p, pE), sub(p, pE)))
		up = unit(sub(p, pE))
		fwd = unit(sub(fwd, scl(up, dot(fwd, up))))
	end

	-- position and velocity only (attitude: see the note above)
	local speed = math.sqrt(GGRAV * oapi.get_mass(hEarth) / r)
	v:defset_status({
		version = 1, status = 0, rbody = hEarth,
		rpos = sub(p, pE), rvel = scl(fwd, speed), vrot = V(0, 0, 0)
	})
end

local function engines_off(v)
	pcall(function()
		v:set_thrustergrouplevel(THGROUP.MAIN, 0)
		v:set_thrustergrouplevel(THGROUP.RETRO, 0)
		v:set_thrustergrouplevel(THGROUP.HOVER, 0)
	end)
end

-- camera state the touch panel steers (keyboard camera keys work too, but the
-- script does not see them, so the next touch move starts from this state)
local cam = {phi = CAM_PHI, tht = CAM_THT, dist = CAM_RELDIST}

local function apply_camera()
	oapi.set_cameramode({mode = 'track', trackmode = 'relative',
		reldist = cam.dist, phi = cam.phi, tht = cam.tht})
end

-- VIEW switch: outside camera <-> 3D cockpit. In the cockpit the look
-- controls turn the head instead of moving the outside camera.
local view = 'external'
local ck = {a = 0, b = 0}      -- cockpit look angles [rad] (args 1/2 of set_cameracockpitdir)

local function external_camera()
	view = 'external'
	cam.phi, cam.tht, cam.dist = CAM_PHI, CAM_THT, CAM_RELDIST
	oapi.set_cameratarget(hShip, 1)
	apply_camera()
	oapi.set_cameraaperture(CAM_FOV * 0.5 * RAD)
end

local function toggle_view()
	if view == 'external' then
		view = 'cockpit'
		ck.a, ck.b = 0, 0
		oapi.set_cameramode({mode = 'cockpit', cockpitmode = 'virtual'})
	else
		view = 'external'
		oapi.set_cameratarget(hShip, 1)
		apply_camera()                 -- back to where the outside camera was
	end
end

------------------------------------------------------------------------
-- Phases
------------------------------------------------------------------------
local phase      = 0
local t_phase    = 0     -- system time the phase started
local autolevel_request = false   -- RESET asks the flight controller to fly back to the start attitude
local eng = {on = false, t = 0, lock = false}   -- main engine: on, throttle 0..1, locked after RESET (see FLY-BY-WIRE)
-- Missions 2 and 3 (functions are filled in further down, see "MISSIONS 2 AND 3").
-- state: nil | 'burn' | 'travel' | 'orbit' | 'align' | 'descent' | 'landed'
local MIS = {state = nil, last_stick = -1e9}
local t_lastpress = -1e9

-- NOTE: Orbiter annotations start a new line at every DOUBLE space,
-- so use single spaces only and \n for line breaks.
local TEXT1 = "ASTRON Sim - Mission 1\n" ..
              "Low Earth orbit, 410 km up\n" ..
              "Below: Southern China.\n" ..
              "Ahead: Hong Kong and the ISS.\n" ..
              "Left, above the horizon: the Moon.\n" ..
              "LEFT stick: look around and zoom.\n" ..
              "RIGHT stick: fly the ship.\n" ..
              "THROTTLE: engine power.\n" ..
              "Arm and press STAGE\n" ..
              "to start ASTRON Sim - Mission 2."

local function place_phase1()
	place(ship, LAT, LNG, ALT, HEADING)
	place(iss,  LAT, LNG, ALT, HEADING, ISS_AHEAD, ISS_UP)
	engines_off(ship)
end

local function enter_phase1()
	oapi.set_pause(false)
	oapi.set_tacc(1)
	-- same Sun/Moon/lighting for every visitor. FIXEDSTATE: do NOT propagate
	-- the vessels along their orbits for the time jump (default mode flung
	-- them to nonsense positions on the PC, 20 Nov); place() sets them anyway.
	oapi.set_simmjd(MJD0, PROP.ORBITAL_FIXEDSTATE + PROP.SORBITAL_FIXEDSTATE)
	oapi.set_focusobject(hShip)
	if MIS.reset then MIS.reset() end   -- leave the Moon: gear up, mission 2/3 state cleared
	-- let Orbiter apply the new time first (1 frame left the ship ~1 deg
	-- west after a reset on the PC, 20 Nov, so wait a few)
	for _ = 1, 5 do proc.skip() end
	place_phase1()
	external_camera()
	autolevel_request = true          -- a visitor may have turned the ship: fly back
	eng.on, eng.lock = false, true    -- next visitor: engine off until the throttle is back at zero
	note:set_text(TEXT1)
	phase   = 1
	t_phase = oapi.get_systime()
end

local function enter_phase2()   -- ASTRON Sim - Mission 2: fly to the Moon (see MIS.start2)
	phase   = 2
	t_phase = oapi.get_systime()
	eng.on  = false
	MIS.start2()
end

local function enter_phase3()   -- ASTRON Sim - Mission 3: land on the Moon (see MIS.start3)
	phase   = 3
	t_phase = oapi.get_systime()
	MIS.start3()
end

------------------------------------------------------------------------
-- Button triggers via nav modes
------------------------------------------------------------------------
local TRIGGERS = {
	{mode = NAVMODE.PROGRADE,   action = 'GO'},
	{mode = NAVMODE.RETROGRADE, action = 'LAND'},
	{mode = NAVMODE.NORMAL,     action = 'RESET'},
}

local function handle(action)
	local now = oapi.get_systime()
	if now - t_lastpress < COOLDOWN then return end
	-- only accepted presses start the cooldown; anything else
	-- (e.g. LAND during phase 1) is ignored and doesn't block the next press
	if action == 'RESET' then
		enter_phase1()
	elseif action == 'VIEW' then
		toggle_view()
	elseif action == 'ENGINE' then
		eng.lock = false               -- operator: unlock a throttle left up (no A1 any more)
		return                         -- no cooldown
	elseif action == 'CAMHOME' then
		-- camera back to its start position (outside view)
		external_camera()
		return                         -- no cooldown: may be pressed often
	elseif action == 'GO' and phase == 1 then
		enter_phase2()
	elseif action == 'LAND' and phase == 2 and MIS.state == 'orbit' then
		enter_phase3()                 -- only once in lunar orbit
	else
		return
	end
	t_lastpress = oapi.get_systime()
end

local function poll_triggers()
	for _, t in ipairs(TRIGGERS) do
		if ship:get_navmode(t.mode) then
			ship:set_navmode(t.mode, false)
			ship:set_angvel(V(0, 0, 0))   -- undo the one-frame RCS kick
			handle(t.action)
		end
	end
end

------------------------------------------------------------------------
-- Debug readout: lets you confirm on the PC that the geometry is right
------------------------------------------------------------------------
local function elev_deg(hBody, pShip, up)
	local d = unit(sub(oapi.get_globalpos(hBody), pShip))
	return math.asin(dot(d, up)) * DEG
end

------------------------------------------------------------------------
-- Label projection
------------------------------------------------------------------------
local function hidden_by_earth(c, q)
	-- does the straight line camera -> q pass through the Earth first?
	local pE = oapi.get_globalpos(hEarth)
	local R  = oapi.get_size(hEarth)
	local d  = sub(q, c)
	local len = math.sqrt(dot(d, d))
	local u  = scl(d, 1 / len)
	local t  = dot(sub(pE, c), u)
	if t <= 0 or t >= len then return false end
	local closest = add(c, scl(u, t))
	return dot(sub(closest, pE), sub(closest, pE)) < R * R * 0.999
end

local function label_target(L)
	if L.lat then
		if L.ref == 'Moon' then                                   -- a place on the Moon
			return oapi.equ_to_global(hMoon, {lng = L.lng * RAD, lat = L.lat * RAD, rad = oapi.get_size(hMoon)}),
				true, oapi.get_globalpos(hMoon)
		end
		return surf(L.lat, L.lng, oapi.get_size(hEarth)), true, oapi.get_globalpos(hEarth)
	elseif L.body then
		L.h = L.h or oapi.get_objhandle(L.body)
		if not L.h then return nil end
		return oapi.get_globalpos(L.h), false
	elseif L.vessel then
		return iss:get_globalpos(), false
	end
end

local function update_labels()
	local c   = oapi.get_cameraglobalpos()
	local fwd = unit(oapi.get_cameraglobaldir())
	-- camera roll follows the ship (track mode 'relative'): up = ship roof projected
	local R   = ship:get_rotationmatrix()
	local shipUp = V(R.m12, R.m22, R.m32)
	local up  = unit(sub(shipUp, scl(fwd, dot(shipUp, fwd))))
	local right = cross(up, fwd)               -- same handedness as the ship axes in place()
	local tanV = math.tan(oapi.get_cameraaperture())
	local vp = oapi.get_viewport_size()
	local aspect = (vp and vp.h and vp.h > 0) and (vp.w / vp.h) or (16 / 9)
	local pE = oapi.get_globalpos(hEarth)

	for _, L in ipairs(LABELS) do
		local show = false
		local sx, sy
		-- at the Moon (lunar orbit / landing) the MOON label would sit in the ground
		local close = MIS.state and MIS.state ~= 'burn' and MIS.state ~= 'travel'
		local at_moon = L.body == 'Moon' and close
		local too_far = L.near_moon and not close
		if L.missions[phase] and not at_moon and not too_far then
			local q, onSurface, centre = label_target(L)
			local d = q and sub(q, c)
			local z = q and dot(d, fwd) or -1
			if z > 0 then
				sx = 0.5 + 0.5 * (dot(d, right) / z) / (tanV * aspect)
				sy = 0.5 - 0.5 * (dot(d, up) / z) / tanV
				local onScreen = sx > 0.01 and sx < 0.85 and sy > 0.05 and sy < 0.97
				local visible
				if onSurface then
					visible = dot(sub(q, centre or pE), sub(c, q)) > 0   -- on the side facing the camera
				else
					visible = not hidden_by_earth(c, q)
				end
				show = onScreen and visible
			end
		end
		if show then
			local charW = 0.6 * LABEL_LINE / aspect   -- approx. width of one capital letter
			local text, x, y
			if L.style == 'mark' then
				text, x, y = '+ ' .. L.text, sx - charW * 0.5, sy - LABEL_LINE * 0.55
			elseif L.style == 'side' then
				text, x, y = '< ' .. L.text, sx + charW * 0.8, sy - LABEL_LINE * 0.55
			else
				local w = #L.text * charW
				text, x, y = L.text, sx - w * 0.5, sy - LABEL_LINE * 0.55 - (L.dy or 0)
			end
			L.note:set_pos(math.max(0, x), math.max(0, y), math.min(1, x + 0.4), y + LABEL_LINE * 1.5)
			if not L.shown then L.note:set_text(text); L.shown = true end
		elseif L.shown then
			L.note:set_text('')
			L.shown = false
		end
	end
end

local function get_status()
	local pS = ship:get_globalpos()
	local up = unit(sub(pS, oapi.get_globalpos(hEarth)))
	local eq = oapi.global_to_equ(hEarth, pS)
	local lng, lat = 0, 0
	if eq then lng, lat = (eq.lng or 0) * DEG, (eq.lat or 0) * DEG end
	-- orientation check: roof vs away-from-Earth and nose vs velocity (1 = perfect)
	local R    = ship:get_rotationmatrix()
	local roof = V(R.m12, R.m22, R.m32)
	local nose = V(R.m13, R.m23, R.m33)
	local vel  = unit(sub(ship:get_globalvel(), oapi.get_globalvel(hEarth)))
	local dI   = sub(iss:get_globalpos(), pS)
	-- numbers for the Mission Control display
	local rel   = sub(pS, oapi.get_globalpos(hEarth))
	local vrel  = sub(ship:get_globalvel(), oapi.get_globalvel(hEarth))
	local dMoon = sub(oapi.get_globalpos(hMoon), pS)
	local dHK   = sub(surf(22.28, 114.17, oapi.get_size(hEarth)), pS)
	return {
		alt_km = (math.sqrt(dot(rel, rel)) - oapi.get_size(hEarth)) / 1000,
		speed = math.sqrt(dot(vrel, vrel)),                  -- m/s relative to Earth
		moon_km = math.sqrt(dot(dMoon, dMoon)) / 1000,
		hk_km = math.sqrt(dot(dHK, dHK)) / 1000,             -- straight-line distance
		view_cockpit = (view == 'cockpit') and 1 or 0,
		engine_on = eng.on and 1 or 0, throttle = eng.t, engine_lock = eng.lock and 1 or 0,
		-- missions 2/3: stage (1 burn 2 travel 3 orbit 4 align 5 descent 6 landed), height above the Moon
		mstate = ({burn = 1, travel = 2, orbit = 3, align = 4, descent = 5, touch = 6, landed = 6})[MIS.state or ''] or 0,
		land_h = MIS.h or 0, land_vz = MIS.vz or 0,   -- descent: height above the ground [m], vertical speed [m/s]
		speed_moon = math.sqrt(dot(sub(ship:get_globalvel(), oapi.get_globalvel(hMoon)),
		                           sub(ship:get_globalvel(), oapi.get_globalvel(hMoon)))),   -- m/s relative to the Moon
		earth_km = math.sqrt(dot(sub(pS, oapi.get_globalpos(hEarth)), sub(pS, oapi.get_globalpos(hEarth)))) / 1000,
		att_err = (MIS.att_err or 0) * DEG,       -- autopilot attitude error [deg]
		fstat = ship:get_flightstatus(),          -- bit 0: 1 = landed
		moon_roofup = dot(roof, unit(sub(pS, oapi.get_globalpos(hMoon)))),   -- 1 = upright on the Moon
		elev = MIS.elev or 0,                     -- terrain height used for the landing [m]
		moon_alt_m = math.sqrt(dot(sub(pS, oapi.get_globalpos(hMoon)), sub(pS, oapi.get_globalpos(hMoon))))
			- oapi.get_size(hMoon),
		mission = phase, lat = lat, lng = lng,
		sun = elev_deg(hSun, pS, up), moon = elev_deg(hMoon, pS, up),
		roofup = dot(roof, up), nosevel = dot(nose, vel), iss = math.sqrt(dot(dI, dI)),
		t_mission = oapi.get_systime() - t_phase, mjd = oapi.get_simmjd(),
		cam_phi = cam.phi, cam_tht = cam.tht, cam_dist = cam.dist,
	}
end

local function show_debug(s)
	if not dbg then return end
	-- single spaces only (a double space starts a new line in annotations)
	dbg:set_text(string.format(
		"mission %d, lat %.1f, lng %.1f, Sun elev %.0f, Moon elev %.0f\n" ..
		"roof-up %.2f, nose-vel %.2f, ISS %.0f m",
		s.mission, s.lat, s.lng, s.sun, s.moon, s.roofup, s.nosevel, s.iss))
end

------------------------------------------------------------------------
-- File channel to console\astron_server.py (touch panel, operator page)
------------------------------------------------------------------------
local function read_file(path)
	local f = io.open(path, 'r')
	if not f then return nil end
	local s = f:read('*a')
	f:close()
	return s
end

local last_seq = nil   -- nil until cmd.txt was first seen
local function poll_commands()
	local s = read_file(IO_DIR .. 'cmd.txt')
	if not s then
		last_seq = last_seq or -1      -- no file yet: every future command is new
		return
	end
	local maxseq = last_seq or -1
	for seq, act in s:gmatch('(%d+)%s+(%u+)') do
		seq = tonumber(seq)
		-- on first sight of an existing file, only remember (ignore old commands)
		if last_seq and seq > last_seq then handle(act) end
		if seq > maxseq then maxseq = seq end
	end
	last_seq = maxseq
end

local function clamp(x, a, b) return math.max(a, math.min(b, x)) end

local function poll_camera(dt)
	local s = read_file(IO_DIR .. 'cam.txt')
	if not s then return end
	local x, y, z = s:match('(%S+)%s+(%S+)%s+(%S+)')
	x, y, z = tonumber(x), tonumber(y), tonumber(z)
	if not (x and y and z) or (x == 0 and y == 0 and z == 0) then return end
	if view == 'cockpit' then
		-- NOTE: which argument is left/right vs up/down is not verified yet
		ck.a = clamp(ck.a + clamp(x, -1, 1) * CAM_RATE * dt, -1.5, 1.5)
		ck.b = clamp(ck.b + clamp(y, -1, 1) * CAM_RATE * dt, -1.2, 1.2)
		oapi.set_cameracockpitdir(ck.a, ck.b, false)
		return
	end
	cam.phi  = cam.phi + clamp(x, -1, 1) * CAM_RATE * dt
	cam.tht  = clamp(cam.tht + clamp(y, -1, 1) * CAM_RATE * dt, -1.5, 1.5)
	cam.dist = clamp(cam.dist * math.exp(clamp(z, -1, 1) * ZOOM_RATE * dt), CAM_DIST_MIN, CAM_DIST_MAX)
	apply_camera()
end

------------------------------------------------------------------------
-- FLY-BY-WIRE (right stick). A script cannot set attitude or spin (see the
-- ATTITUDE note), but it CAN fire the rotation thrusters. Measured on the PC
-- (ASTRON_RCSTEST, 20 Nov), in ship axes (x right, y up, z forward):
--   PITCHUP +x  PITCHDOWN -x   YAWLEFT +y  YAWRIGHT -y   BANKLEFT -z  BANKRIGHT +z
-- The stick asks for a turn RATE; thrusters are fired to reach it. Stick
-- centred = rate 0, so the ship steadies itself (no tumbling).
-- After RESET an autopilot uses the same thrusters to fly back to the start
-- attitude (nose along the flight path, roof away from Earth).
------------------------------------------------------------------------
local FLY_MAX   = {pitch = 0.15, yaw = 0.08, roll = 0.20}   -- rad/s at full stick
local FLY_GAIN  = 40       -- thruster level per rad/s of rate error
local FLY_DEAD  = 0.0015   -- rad/s; smaller errors are left alone (no thruster flicker)
local AUTO_GAIN = 0.6      -- 1/s: wanted turn rate per rad of attitude error
local AUTO_DONE = 0.5 * RAD
local fly = {p = 0, y = 0, r = 0}     -- stick: pitch up +, yaw right +, roll right +
-- MAIN ENGINE (mission 1): the THROTTLE slider alone sets the power (eng.t);
-- limited so a visitor cannot leave orbit.
local ENGINE_MAX  = 0.4           -- main engine level at full throttle (0..1)
local ENGINE_ZERO = 0.05          -- throttle below this = engine off
local auto = {on = false, sign = 1, last = nil, rising = 0, err = 0}

local GROUPS = {
	x = {pos = 'ATT_PITCHUP', neg = 'ATT_PITCHDOWN'},
	y = {pos = 'ATT_YAWLEFT', neg = 'ATT_YAWRIGHT'},
	z = {pos = 'ATT_BANKRIGHT', neg = 'ATT_BANKLEFT'},
}
local function fire(axis, level)
	local g = GROUPS[axis]
	ship:set_thrustergrouplevel(THGROUP[g.pos], math.max(0, math.min(1, level)))
	ship:set_thrustergrouplevel(THGROUP[g.neg], math.max(0, math.min(1, -level)))
end

local function thrusters_off()
	for axis, _ in pairs(GROUPS) do fire(axis, 0) end
end

-- rotation still needed to reach a target attitude, in ship axes (rad).
-- Default target: "nose along velocity, roof away from Earth". Missions 2/3
-- pass their own target (nose direction, roof direction; global frame).
local function attitude_error(fwd, up)
	if not fwd then
		local pE  = oapi.get_globalpos(hEarth)
		up  = unit(sub(ship:get_globalpos(), pE))
		local vel = sub(ship:get_globalvel(), oapi.get_globalvel(hEarth))
		fwd = unit(sub(vel, scl(up, dot(vel, up))))
	end
	up = unit(sub(up, scl(fwd, dot(up, fwd))))      -- make the roof exactly perpendicular to the nose
	local right = cross(up, fwd)
	local R  = ship:get_rotationmatrix()
	local cx, cy, cz = V(R.m11, R.m21, R.m31), V(R.m12, R.m22, R.m32), V(R.m13, R.m23, R.m33)
	local tx = V(dot(cx, right), dot(cy, right), dot(cz, right))
	local ty = V(dot(cx, up),    dot(cy, up),    dot(cz, up))
	local tz = V(dot(cx, fwd),   dot(cy, fwd),   dot(cz, fwd))
	local w = scl(add(add(cross(V(1, 0, 0), tx), cross(V(0, 1, 0), ty)), cross(V(0, 0, 1), tz)), 0.5)
	local err = math.acos(math.max(-1, math.min(1, (tx.x + ty.y + tz.z - 1) / 2)))
	return w, err
end

local function start_autolevel()
	auto.on, auto.last, auto.rising = true, nil, 0
end

local AUTO_MAX_M23 = {pitch = 0.35, yaw = 0.2, roll = 0.35}   -- faster autopilot turns in missions 2/3
-- usable angular acceleration per ship axis [rad/s^2], the weaker direction of
-- the RCS test (PITCHDOWN 0.106, YAW 0.056, BANK 0.16), with some margin
local AXIS_ACC = {x = 0.09, y = 0.045, z = 0.13}

local function update_flight()
	if autolevel_request then autolevel_request = false; start_autolevel() end
	if MIS.state == 'landed' then      -- on the Moon: everything off, nothing to steer
		thrusters_off()
		ship:set_thrustergrouplevel(THGROUP.MAIN, 0)
		ship:set_thrustergrouplevel(THGROUP.HOVER, 0)
		return
	end
	local want
	local stick = math.abs(fly.p) + math.abs(fly.y) + math.abs(fly.r) > 0
	-- missions 2/3: target attitude chosen by the mission (nil = none)
	local tf, tu = nil, nil
	if phase >= 2 and MIS.target then tf, tu = MIS.target(stick) end
	local maxr = (phase >= 2) and AUTO_MAX_M23 or FLY_MAX
	if stick and not (phase == 3 and MIS.state ~= 'landed') then
		auto.on = false                -- the visitor flies: autopilot off (not during the landing)
		MIS.last_stick = oapi.get_systime()
		want = V(fly.p * FLY_MAX.pitch, -fly.y * FLY_MAX.yaw, fly.r * FLY_MAX.roll)
	elseif auto.on or tf then
		local w, err = attitude_error(tf, tu)
		auto.err, MIS.att_err = err, err
		if not tf and err < AUTO_DONE then
			auto.on = false
			want = V(0, 0, 0)
		else
			-- STEERING SIGN = -1 (measured in the mission 2 log, 20 Nov: with +1 the
			-- autopilot settled exactly 180 deg from its target; the earlier mission 1
			-- auto-level only worked because an automatic sign flip found -1).
			-- Braking curve: per axis never turn faster than the thrusters can stop
			-- in the remaining angle (v = sqrt(2 a angle)).
			auto.last = err
			want = V(0, 0, 0)
			local lim = {x = maxr.pitch, y = maxr.yaw, z = maxr.roll}
			for _, a in ipairs({'x', 'y', 'z'}) do
				local c = -w[a]
				local v = math.min(math.abs(c) * AUTO_GAIN * 2,
				                   math.sqrt(2 * AXIS_ACC[a] * math.abs(c)) * 0.7, lim[a])
				want[a] = (c >= 0) and v or -v
			end
		end
	else
		want = V(0, 0, 0)              -- hold still
	end
	local w = ship:get_angvel()
	MIS.dbg = {want = want, w = w}
	for _, axis in ipairs({'x', 'y', 'z'}) do
		local e = want[axis] - w[axis]
		fire(axis, math.abs(e) < FLY_DEAD and 0 or e * FLY_GAIN)
	end
	-- main engine: mission 1 = throttle; missions 2/3 = set by the mission
	-- THROTTLE alone (20 Nov, A1 not wired): engine runs above 5 %. After a RESET
	-- (or at start) it stays locked until the slider has been pulled back to zero,
	-- so a slider left up by the last visitor does not fire the engine at once.
	if eng.t < ENGINE_ZERO then eng.lock = false end
	eng.on = (phase == 1) and not eng.lock and eng.t >= ENGINE_ZERO
	local main = eng.on and eng.t * ENGINE_MAX or 0
	if phase >= 2 then main = MIS.main_level or 0 end
	ship:set_thrustergrouplevel(THGROUP.MAIN, main)
	ship:set_thrustergrouplevel(THGROUP.HOVER, (phase >= 2 and MIS.hover_level) or 0)
end

local function poll_fly()
	local s = read_file(IO_DIR .. 'fly.txt')
	if not s then return end
	local p, y, r, t = s:match('(%S+)%s+(%S+)%s+(%S+)%s*(%S*)')
	fly.p = clamp(tonumber(p) or 0, -1, 1)
	fly.y = clamp(tonumber(y) or 0, -1, 1)
	fly.r = clamp(tonumber(r) or 0, -1, 1)
	eng.t = clamp(tonumber(t) or 0, 0, 1)
end

------------------------------------------------------------------------
-- MISSIONS 2 AND 3
-- Mission 2 (interactive): STAGE -> trans-lunar burn -> the journey (3 days
-- compressed into ~30 s): the ship moves where its nose points, the visitor
-- steers with the RIGHT stick, an autopilot assists when nobody steers ->
-- lunar orbit over a sunlit area. GEARS -> Mission 3 (automatic): line up,
-- powered descent on the hover engines, touchdown as a real "landed" state.
-- Positions/velocities are set with defset_status (that works from a script;
-- attitude is steered with the thrusters by update_flight via MIS.target).
------------------------------------------------------------------------
local M2_BURN       = 3        -- s of trans-lunar injection burn (main engine flame)
local M2_START_KM   = 60000    -- journey starts this far from the Moon's centre
local M2_ARRIVE_KM  = 7000     -- closer than this: lunar orbit insertion
local M2_MAX_KM     = 120000   -- cannot get further away than this
local M2_TIME       = 30       -- s for the whole journey when pointing at the Moon
if os.getenv and os.getenv('ASTRON_FAST') == '1' then M2_TIME = 8 end   -- quicker tests
local M2_ASSIST     = 3        -- s without stick input -> autopilot points at the Moon
local M2_HINT_DEG   = 25       -- show "turn toward the Moon" beyond this angle
local LUNAR_ALT     = 60e3     -- m, lunar orbit altitude
-- Landing site: Apollo 11 Tranquility Base (flat mare). At MJD0 the Sun is 21 deg
-- up there and the Earth 62 deg up (ASTRON_SITETEST, 20 Nov; the Chang'e sites
-- are in the dark at this time). A random spot under the orbit was a 28 deg slope.
local SITE_LNG, SITE_LAT = 23.473, 0.674
local SITE_NAME     = "Tranquility Base, where Apollo 11 landed in 1969"
local ORBIT_LEAD    = 2.5      -- deg west of the site where the lunar orbit starts
local M3_H0         = 1000     -- m above the ground where the powered descent starts
local M3_V0         = 90       -- m/s sink rate at the start (and the maximum)
local M3_BRAKE      = 4.2      -- m/s^2 braking the profile asks for (hover engines manage ~4.8 on the Moon)
local M3_KP, M3_KI  = 0.08, 0.03   -- hover engine control: level per m/s of sink-rate error (+ integral)
local M3_ALIGN_MAX  = 8        -- s at most to line up before the descent starts
local M3_ALIGN_DEG  = 10       -- descent starts once the attitude is this good

local function moon()
	return oapi.get_globalpos(hMoon), oapi.get_size(hMoon), GGRAV * oapi.get_mass(hMoon)
end

local function moon_set_state(rpos, rvel)
	-- NO vrot here: defset_status starts from the current state, so leaving vrot
	-- out keeps the ship's real spin. Passing vrot = 0 every frame (first version)
	-- made the thrusters' controller see "no rotation" and the ship tumbled.
	ship:defset_status({version = 1, status = 0, rbody = hMoon, rpos = rpos, rvel = rvel})
end

local function ship_axes()
	local R = ship:get_rotationmatrix()
	return V(R.m11, R.m21, R.m31), V(R.m12, R.m22, R.m32), V(R.m13, R.m23, R.m33)   -- right, roof, nose
end

local function fmt_int(x)                      -- 54321 -> "54,321"
	local s = string.format('%d', math.floor(x + 0.5))
	local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
	return (out:gsub('^,', ''))
end

local function set_cam_tht(tht)
	cam.tht = tht
	if view == 'external' then apply_camera() end
end

-- ---------------- Mission 2 ----------------
function MIS.start2()
	MIS.state, MIS.t0 = 'burn', oapi.get_systime()
	MIS.main_level, MIS.hover_level = 1.0, nil
	MIS.last_stick = -1e9
	external_camera()
	note:set_text("ASTRON Sim - Mission 2\n" ..
	              "Trans-lunar injection burn!\n" ..
	              "Main engine at full power:\n" ..
	              "leaving Earth orbit for the Moon.")
end

local function begin_travel()
	local pM = moon()
	local dE = unit(sub(oapi.get_globalpos(hEarth), pM))          -- Moon -> Earth
	local dS = unit(sub(oapi.get_globalpos(hSun), pM))            -- Moon -> Sun
	local perp = unit(sub(dS, scl(dE, dot(dS, dE))))
	-- arrive from the Earth side, turned 40 deg toward the Sun: a well-lit Moon ahead
	local dir0 = unit(add(scl(dE, math.cos(40 * RAD)), scl(perp, math.sin(40 * RAD))))
	MIS.pos = scl(dir0, M2_START_KM * 1000)                       -- relative to the Moon
	moon_set_state(MIS.pos, scl(dir0, -2000))
	MIS.state, MIS.t0, MIS.tlast = 'travel', oapi.get_systime(), oapi.get_systime()
	MIS.main_level = nil
	set_cam_tht(-0.35)          -- camera a little higher: the Moon shows above the ship
	MIS.last_stick = -1e9       -- autopilot points the ship at the Moon until the visitor steers
end

local function moon_point(lng_deg, lat_deg, r)          -- global position on/above the Moon
	return oapi.equ_to_global(hMoon, {lng = lng_deg * RAD, lat = lat_deg * RAD, rad = r})
end

local function enter_lunar_orbit()
	local pM, RM, GM = moon()
	local r = RM + LUNAR_ALT
	-- start a little west of Tranquility Base, flying east toward it
	local p = moon_point(SITE_LNG - ORBIT_LEAD, SITE_LAT, r)
	local up = unit(sub(p, pM))
	local east = unit(sub(moon_point(SITE_LNG - ORBIT_LEAD + 0.01, SITE_LAT, r), p))
	east = unit(sub(east, scl(up, dot(east, up))))
	moon_set_state(sub(p, pM), scl(east, math.sqrt(GM / r)))
	MIS.state, MIS.t0 = 'orbit', oapi.get_systime()
	set_cam_tht(CAM_THT)
	note:set_text("ASTRON Sim - Mission 2 complete!\n" ..
	              "Lunar orbit, 60 km above the Moon.\n" ..
	              "Ahead: " .. SITE_NAME .. ".\n" ..
	              "Press GEARS to land:\n" ..
	              "ASTRON Sim - Mission 3.")
end

local function update_travel(now)
	local dt = math.min(0.2, now - (MIS.tlast or now))
	MIS.tlast = now
	local pM = moon()
	local _, roof, nose = ship_axes()
	local dist = math.sqrt(dot(MIS.pos, MIS.pos))
	local toMoon = scl(MIS.pos, -1 / dist)
	-- the ship moves where it points; pointing away from the Moon stops it
	local c = dot(nose, toMoon)
	local speed = (M2_START_KM - M2_ARRIVE_KM) * 1000 / M2_TIME   -- "time-lapse" speed [m/s]
	MIS.pos = add(MIS.pos, scl(nose, speed * math.max(0, c) * dt))
	dist = math.sqrt(dot(MIS.pos, MIS.pos))
	if dist > M2_MAX_KM * 1000 then MIS.pos = scl(MIS.pos, M2_MAX_KM * 1000 / dist) end
	if dist < M2_ARRIVE_KM * 1000 then enter_lunar_orbit(); return end
	moon_set_state(MIS.pos, scl(nose, 2000))
	-- debug log (ASTRON_M2LOG=1): pointing error, spin, wanted spin
	if MIS.log == nil then MIS.log = (os.getenv and os.getenv('ASTRON_M2LOG') == '1') and io.open(IO_DIR .. 'm2log.txt', 'w') or false end
	if MIS.log and MIS.dbg and now - (MIS.tlog or 0) > 0.25 then
		MIS.tlog = now
		local d = MIS.dbg
		MIS.log:write(string.format('%6.2f point-err %6.1f  w (%6.3f %6.3f %6.3f)  want (%6.3f %6.3f %6.3f)\n',
			now - MIS.t0, math.acos(math.max(-1, math.min(1, c))) * DEG, d.w.x, d.w.y, d.w.z, d.want.x, d.want.y, d.want.z))
		MIS.log:flush()
	end
	-- text: distance + steering hint
	if now - (MIS.ttext or 0) > 0.3 then
		MIS.ttext = now
		local hint = "RIGHT stick: keep the Moon ahead."
		local ang = math.acos(math.max(-1, math.min(1, c))) * DEG
		if ang > M2_HINT_DEG then
			local right = cross(roof, nose)
			local lx, ly = dot(toMoon, right), dot(toMoon, roof)
			local h = (math.abs(lx) > math.abs(ly)) and (lx > 0 and "RIGHT" or "LEFT") or (ly > 0 and "UP" or "DOWN")
			hint = "Turn " .. h .. " toward the Moon!"
		end
		note:set_text("ASTRON Sim - Mission 2\n" ..
		              "Flying to the Moon: 3 days in 30 seconds\n" ..
		              "Distance to the Moon: " .. fmt_int(dist / 1000 - 1737) .. " km\n" ..
		              hint)
	end
end

-- ---------------- Mission 3 ----------------
function MIS.start3()
	MIS.state, MIS.t0 = 'align', oapi.get_systime()
	pcall(function() ship:Gear(1) end)                            -- landing gear down
	local pM = moon()
	local up = unit(sub(ship:get_globalpos(), pM))
	local vel = sub(ship:get_globalvel(), oapi.get_globalvel(hMoon))
	MIS.land_up = up
	MIS.land_fwd = unit(sub(vel, scl(up, dot(vel, up))))
	note:set_text("ASTRON Sim - Mission 3\n" ..
	              "Landing on the Moon.\n" ..
	              "Gear down. Lining up for the descent...")
end

local function begin_descent(now)
	local pM, RM = moon()
	-- terrain height below the ship = altitude above mean radius - altitude above
	-- the ground. (get_surfaceelevation gave ~172 km here: wrong body, 20 Nov test)
	local elev = 0
	pcall(function()
		elev = ship:get_altitude(ALTMODE.MEANRAD) - ship:get_altitude(ALTMODE.GROUND)
	end)
	if not elev or elev ~= elev or math.abs(elev) > 12000 then elev = 0 end   -- implausible: mean radius
	MIS.elev = elev
	MIS.base_r = RM + elev
	-- Start ONCE M3_H0 above the terrain, sinking; from here the ship really
	-- flies (no more position setting). A free-flight position below the Moon's mean
	-- radius is rejected by Orbiter (the ship ended up 174 km away, 20 Nov test),
	-- and low plains ARE below the mean radius, so the touchdown must be flown.
	-- Straight down onto Tranquility Base (the orbit passes right over it).
	local up = unit(sub(moon_point(SITE_LNG, SITE_LAT, RM), pM))
	MIS.land_up = up
	MIS.land_fwd = unit(sub(MIS.land_fwd, scl(up, dot(MIS.land_fwd, up))))
	moon_set_state(scl(up, math.max(MIS.base_r + M3_H0, RM + 300)), scl(up, -M3_V0))
	MIS.state, MIS.t0, MIS.tlast = 'descent', now, now
	MIS.I = 0.2                                                     -- hover level guess (refined by the controller)
	MIS.ttext = 0
end

local function touchdown()
	-- the ship is on its gear: hover engines off; the attitude control keeps it
	-- upright for 3 s more ('touch'), then everything off ('landed')
	MIS.hover_level, MIS.main_level = nil, nil
	ship:set_thrustergrouplevel(THGROUP.HOVER, 0)
	MIS.state, MIS.t0 = 'touch', oapi.get_systime()
	note:set_text("TOUCHDOWN!\n" ..
	              "ASTRON Sim - Mission 3 complete.\n" ..
	              "You landed at " .. SITE_NAME .. ".\n" ..
	              "Look up with the LEFT stick:\n" ..
	              "the Earth is in the sky.")
end

local function update_descent(now)
	local dt = math.min(0.2, now - (MIS.tlast or now))
	MIS.tlast = now
	local pM = moon()
	local rel = sub(ship:get_globalpos(), pM)
	local up = unit(rel)
	local h = nil
	pcall(function() h = ship:get_altitude(ALTMODE.GROUND) end)      -- height above the terrain
	if not h or h ~= h then h = math.sqrt(dot(rel, rel)) - MIS.base_r end
	local vz = dot(sub(ship:get_globalvel(), oapi.get_globalvel(hMoon)), up)   -- + = climbing
	-- wanted sink rate: a braking curve the hover engines can follow
	-- (v = sqrt(2 a h)); the first version asked for more than they can brake
	-- and the ship hit the ground at 55 m/s (20 Nov test)
	-- last metres: gentle and smooth (1.2 m/s + 15 % of the height), so a jumpy
	-- ground reading over rough terrain cannot make it cut the engines
	-- (h is measured at the ship's centre: the gear touches at about h = 5 m)
	local vt = -math.max(1.2, math.min(M3_V0, math.sqrt(2 * M3_BRAKE * math.max(0, h - 5)), 1.2 + 0.35 * math.max(0, h - 5)))
	local e = vt - vz
	MIS.I = math.max(0, math.min(1, MIS.I + M3_KI * e * dt))
	local lo = (h < 30) and 0.12 or 0                               -- never fully off near the ground
	MIS.hover_level = math.max(lo, math.min(1, MIS.I + M3_KP * e))
	MIS.h, MIS.vz = h, vz
	if os.getenv and os.getenv('ASTRON_M2LOG') == '1' then
		MIS.dlog = MIS.dlog or io.open(IO_DIR .. 'm3log.txt', 'w')
		if now - (MIS.tdl or 0) > 0.5 then
			MIS.tdl = now
			MIS.dlog:write(string.format('t %5.1f  h %7.1f  vz %7.2f  want %7.2f  hover %.2f  roof-up %.3f\n',
				now - MIS.t0, h, vz, vt, MIS.hover_level, dot(select(2, ship_axes()), up)))
			MIS.dlog:flush()
		end
	end
	if now - (MIS.ttext or 0) > 0.25 then
		MIS.ttext = now
		note:set_text("ASTRON Sim - Mission 3\n" ..
		              "Powered descent on the hover engines\n" ..
		              "Altitude: " .. fmt_int(math.max(0, h)) .. " m\n" ..
		              string.format("Vertical speed: %.0f m/s", vz))
	end
	local landed = false
	pcall(function() landed = ship:get_groundcontact() or (ship:get_flightstatus() % 2 == 1) end)
	if landed or now - MIS.t0 > 90 then touchdown() end
end

-- ---------------- shared ----------------
-- target attitude for the autopilot (nil = no autopilot); stick = visitor steering now
function MIS.target(stick)
	local s = MIS.state
	local pM = moon()
	if s == 'travel' then
		if stick or oapi.get_systime() - MIS.last_stick < M2_ASSIST then return nil end
		local toMoon = unit(sub(pM, ship:get_globalpos()))
		local _, roof = ship_axes()
		return toMoon, roof                                         -- point at the Moon, keep the roll
	elseif s == 'orbit' or s == 'align' then
		local up = unit(sub(ship:get_globalpos(), pM))
		local vel = sub(ship:get_globalvel(), oapi.get_globalvel(hMoon))
		return unit(sub(vel, scl(up, dot(vel, up)))), up             -- level over the Moon
	elseif s == 'descent' or s == 'touch' then
		local up = unit(sub(ship:get_globalpos(), pM))                -- stay upright over the real ground
		return unit(sub(MIS.land_fwd, scl(up, dot(MIS.land_fwd, up)))), up
	end
	return nil
end

function MIS.update(now)
	local s = MIS.state
	if s == 'burn' then
		if now - MIS.t0 >= M2_BURN then begin_travel() end
	elseif s == 'travel' then
		update_travel(now)
	elseif s == 'align' then
		if (auto.err or 1) < M3_ALIGN_DEG * RAD or now - MIS.t0 > M3_ALIGN_MAX then begin_descent(now) end
	elseif s == 'descent' then
		update_descent(now)
	elseif s == 'touch' then
		if now - MIS.t0 > 3 then MIS.state = 'landed'; thrusters_off() end
	end
end

function MIS.reset()
	if MIS.state then pcall(function() ship:Gear(0) end) end       -- gear up again
	MIS.state, MIS.main_level, MIS.hover_level = nil, nil, nil
	MIS.last_stick = -1e9
	pcall(function() ship:set_thrustergrouplevel(THGROUP.HOVER, 0) end)
end

local function write_status(s)
	local f = io.open(IO_DIR .. 'status.tmp', 'w')
	if not f then return end       -- Astron_io folder missing: server not started yet
	local parts = {}
	for k, v in pairs(s) do parts[#parts + 1] = string.format('"%s": %.6g', k, v) end
	f:write('{', table.concat(parts, ', '), '}\n')
	f:close()
	os.remove(IO_DIR .. 'status.json')
	os.rename(IO_DIR .. 'status.tmp', IO_DIR .. 'status.json')
end

------------------------------------------------------------------------
-- Main loop
------------------------------------------------------------------------
if KIOSK then
	oapi.set_maininfovisibilitymode(1)   -- 0 show, 1 hide, 2 auto-hide
	oapi.set_mainmenuvisibilitymode(1)
end

-- Geometry scan (ASTRON_SCAN=1): for several times and start longitudes,
-- where are the Sun, the Moon and Hong Kong as seen from the ship?
-- Writes Astron_io/scan.txt. Used to choose MJD0 / LNG.
if os.getenv and os.getenv('ASTRON_SCAN') == '1' then
	local f = io.open(IO_DIR .. 'scan.txt', 'w')
	local HK_LAT, HK_LNG = 22.28, 114.17
	f:write('dt_h  lat  lng   sunEl moonEl moonAzRel  hkDep hkAzRel hkDist_km\n')
	for step = 0, 16 do
		local dt_h = -4 + step * 0.25
		oapi.set_simmjd(MJD0 + dt_h / 24, PROP.ORBITAL_FIXEDSTATE + PROP.SORBITAL_FIXEDSTATE)
		for _ = 1, 3 do proc.skip() end
		for _, lat in ipairs({22.0, 24.0}) do
			for lng = 103, 113, 1 do
				local r  = oapi.get_size(hEarth) + ALT
				local pE = oapi.get_globalpos(hEarth)
				local p  = surf(lat, lng, r)
				local up = unit(sub(p, pE))
				local east  = unit(sub(surf(lat, lng + 0.001, r), p))
				local north = unit(sub(surf(lat + 0.001, lng, r), p))
				local function look(q)
					local d = unit(sub(q, p))
					local el = math.asin(dot(d, up)) * DEG
					local az = math.atan2(dot(d, east), dot(d, north)) * DEG   -- 0 north, 90 east
					return el, az - HEADING                                    -- relative to flight path
				end
				local sunEl = look(oapi.get_globalpos(hSun))
				local moonEl, moonAz = look(oapi.get_globalpos(hMoon))
				local hk = surf(HK_LAT, HK_LNG, oapi.get_size(hEarth))
				local hkEl, hkAz = look(hk)
				local dkm = math.sqrt(dot(sub(hk, p), sub(hk, p))) / 1000
				f:write(string.format('%5.2f %4.0f %4.0f  %5.1f %6.1f %8.1f  %6.1f %7.1f %7.0f\n',
					dt_h, lat, lng, sunEl, moonEl, moonAz, -hkEl, hkAz, dkm))
			end
		end
	end
	f:close()
end

enter_phase1()

-- State dump (ASTRON_DUMP=1): Earth-relative position/velocity of ship and
-- station after placement, for the scenario's RPOS/RVEL and tools\calc_arot.lua
if os.getenv and os.getenv('ASTRON_DUMP') == '1' then
	for _ = 1, 3 do proc.skip() end     -- defset_status is applied at the next step
	local f = io.open(IO_DIR .. 'dump.txt', 'w')
	for _, it in ipairs({{'ship', ship}, {'iss', iss}}) do
		local st = it[2]:get_status(1)
		f:write(string.format('%s %.2f %.2f %.2f %.3f %.3f %.3f\n', it[1],
			st.rpos.x, st.rpos.y, st.rpos.z, st.rvel.x, st.rvel.y, st.rvel.z))
	end
	f:close()
end

-- RCS test (ASTRON_RCSTEST=1): which rotation thruster group spins the ship
-- which way? Fires each group for 0.5 s, logs the change of angular velocity
-- (rad/s, ship axes x right, y up, z forward) to Astron_io/rcs.txt.
if os.getenv and os.getenv('ASTRON_RCSTEST') == '1' then
	local f = io.open(IO_DIR .. 'rcs.txt', 'w')
	local function wait_sim(s)
		local t = oapi.get_simtime()
		while oapi.get_simtime() - t < s do proc.skip() end
	end
	local function stop_rotation()
		ship:set_navmode(NAVMODE.KILLROT, true)
		local t = oapi.get_systime()
		while oapi.get_systime() - t < 8 do
			local w = ship:get_angvel()
			if math.abs(w.x) + math.abs(w.y) + math.abs(w.z) < 0.0005 then break end
			proc.skip()
		end
		ship:set_navmode(NAVMODE.KILLROT, false)
	end
	for _, g in ipairs({'ATT_PITCHUP', 'ATT_PITCHDOWN', 'ATT_YAWLEFT', 'ATT_YAWRIGHT', 'ATT_BANKLEFT', 'ATT_BANKRIGHT'}) do
		stop_rotation()
		local w0 = ship:get_angvel()
		ship:set_thrustergrouplevel(THGROUP[g], 1)
		wait_sim(0.5)
		ship:set_thrustergrouplevel(THGROUP[g], 0)
		proc.skip()
		local w1 = ship:get_angvel()
		f:write(string.format('%-14s dw = (%7.4f %7.4f %7.4f)  level-after %.2f\n', g,
			w1.x - w0.x, w1.y - w0.y, w1.z - w0.z, ship:get_thrustergrouplevel(THGROUP[g])))
	end
	stop_rotation()
	f:close()
end

-- landing site test (ASTRON_SITETEST=1): Sun height at famous lunar landing sites
if os.getenv and os.getenv('ASTRON_SITETEST') == '1' then
	local f = io.open(IO_DIR .. 'sites.txt', 'w')
	local pM, RM = oapi.get_globalpos(hMoon), oapi.get_size(hMoon)
	local pS, pE = oapi.get_globalpos(hSun), oapi.get_globalpos(hEarth)
	local sites = {
		{'Apollo 11 Tranquility Base', 23.473, 0.674}, {'Apollo 12', -23.42, -3.01},
		{'Apollo 15 Hadley', 3.63, 26.13}, {'Apollo 17 Taurus-Littrow', 30.77, 20.19},
		{"Chang'e 3 (Mare Imbrium)", -19.51, 44.12}, {"Chang'e 4 (far side)", 177.6, -45.4},
		{"Chang'e 5 (Oceanus Procellarum)", -51.8, 43.06}, {"Chang'e 6 (far side)", -153.98, -41.64},
	}
	for _, s in ipairs(sites) do
		local p = oapi.equ_to_global(hMoon, {lng = s[2] * RAD, lat = s[3] * RAD, rad = RM})
		local up = unit(sub(p, pM))
		local sunEl = math.asin(dot(unit(sub(pS, p)), up)) * DEG
		local earthEl = math.asin(dot(unit(sub(pE, p)), up)) * DEG
		f:write(string.format('%-34s sun %6.1f deg   earth %6.1f deg\n', s[1], sunEl, earthEl))
	end
	f:close()
end

-- defset test (ASTRON_DEFTEST=1): does setting the position every frame turn
-- the ship? Writes Astron_io/deftest.txt.
if os.getenv and os.getenv('ASTRON_DEFTEST') == '1' then
	local f = io.open(IO_DIR .. 'deftest.txt', 'w')
	local function axes() local R = ship:get_rotationmatrix(); return V(R.m12, R.m22, R.m32), V(R.m13, R.m23, R.m33), R end
	local function euler_of(R)
		return V(math.atan2(R.m23, R.m33), -math.asin(math.max(-1, math.min(1, R.m13))), math.atan2(R.m12, R.m11))
	end
	local function ang(a, b) return math.acos(math.max(-1, math.min(1, dot(a, b)))) * DEG end
	for _ = 1, 30 do proc.skip() end
	local st = ship:get_status(1)
	local _, _, R = axes()
	local e = euler_of(R)
	local g = ship:get_globalorientation()
	f:write(string.format("status.arot (%.4f %.4f %.4f)\neuler(R)    (%.4f %.4f %.4f)\nglobalorient(%.4f %.4f %.4f)\n",
		st.arot.x, st.arot.y, st.arot.z, e.x, e.y, e.z, g.x, g.y, g.z))
	local variants = {
		{'A vrot=0', function(s) return {version = 1, status = 0, rbody = hEarth, rpos = s.rpos, rvel = s.rvel, vrot = V(0, 0, 0)} end},
		{'B pos+vel only', function(s) return {version = 1, status = 0, rbody = hEarth, rpos = s.rpos, rvel = s.rvel} end},
		{'C + arot(R), vrot', function(s)
			local _, _, Rn = axes()
			return {version = 1, status = 0, rbody = hEarth, rpos = s.rpos, rvel = s.rvel, arot = euler_of(Rn), vrot = ship:get_angvel()} end},
	}
	for _, vt in ipairs(variants) do
		local roof0, nose0 = axes()
		local t = oapi.get_systime()
		while oapi.get_systime() - t < 2 do
			ship:defset_status(vt[2](ship:get_status(1)))
			proc.skip()
		end
		for _ = 1, 3 do proc.skip() end
		local roof1, nose1 = axes()
		f:write(string.format("%-20s turned: nose %.2f deg, roof %.2f deg\n", vt[1], ang(nose0, nose1), ang(roof0, roof1)))
	end
	f:close()
end

-- Self-test: start Orbiter with environment variable ASTRON_AUTOTEST=1 and
-- the script presses GO after 8 s and RESET after 16 s (system time).
local AUTOTEST = os.getenv and os.getenv('ASTRON_AUTOTEST') == '1'
local t_start  = oapi.get_systime()
local auto_go, auto_reset = false, false
local t_io, t_status = -1e9, -1e9

while true do
	poll_triggers()
	local now = oapi.get_systime()
	if now - t_io >= IO_PERIOD then
		local dt = (t_io < 0) and 0 or (now - t_io)
		t_io = now
		poll_commands()
		poll_camera(math.min(dt, 0.2))
		poll_fly()
	end
	MIS.update(now)
	update_flight()
	if AUTOTEST then
		local t = oapi.get_systime() - t_start
		if not auto_go and t > 8 then auto_go = true; handle('GO') end
		if not auto_reset and t > 16 then auto_reset = true; handle('RESET') end
	end
	if phase == 1 and oapi.get_systime() - t_phase > IDLE_REPLACE then
		-- drifted east and the fixed attitude no longer matches the horizon:
		-- full reset (same date + position, where the scenario AROT is right)
		enter_phase1()
	end
	update_labels()
	if dbg or now - t_status >= STATUS_PERIOD then
		local s = get_status()
		show_debug(s)
		if now - t_status >= STATUS_PERIOD then t_status = now; write_status(s) end
	end
	proc.skip()
end
