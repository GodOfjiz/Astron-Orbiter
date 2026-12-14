-- Minimal fake Orbiter API to dry-run AstronDemo.lua outside Orbiter.
PI=math.pi; RAD=PI/180; DEG=180/PI; GGRAV=6.67259e-11
NAVMODE={KILLROT=1,HLEVEL=2,PROGRADE=3,RETROGRADE=4,NORMAL=5,ANTINORMAL=6,HOLDALT=7}
THGROUP={MAIN=0,RETRO=1,HOVER=2,ATT_PITCHUP=3,ATT_PITCHDOWN=4,ATT_YAWLEFT=5,ATT_YAWRIGHT=6,ATT_BANKLEFT=7,ATT_BANKRIGHT=8}
ALTMODE={MEANRAD=0,GROUND=1}
PROP={ORBITAL_ELEMENTS=0,ORBITAL_FIXEDSTATE=1,ORBITAL_FIXEDSURF=2,SORBITAL_ELEMENTS=0,SORBITAL_FIXEDSTATE=16,SORBITAL_FIXEDSURF=32,SORBITAL_DESTROY=48}

local frame, systime, simmjd = 0, 0, 0
local log = {}
local function L(s) log[#log+1]=s; print(s) end
local EARTH_R, EARTH_M = 6371010, 5.973698968e24
local EPOS = {x=1.4e11, y=0, z=2e10}     -- Earth somewhere in the solar system
local ROT = 0.7                           -- fake Earth rotation angle

local handles = {Earth={}, Moon={}, Sun={}}
local function V(x,y,z) return {x=x,y=y,z=z} end

local function mkvessel(name)
  -- start like the scenario: its AROT (deg) -> R = Rx(a) Ry(b) Rz(g) (VesselAPI.h)
  local a,b,g = -23.4393*RAD, 26.8835*RAD, 66.0*RAD
  local ca,sa,cb,sb,cg,sg=math.cos(a),math.sin(a),math.cos(b),math.sin(b),math.cos(g),math.sin(g)
  local function mul(A,B) local C={} for i=1,3 do C[i]={} for j=1,3 do C[i][j]=A[i][1]*B[1][j]+A[i][2]*B[2][j]+A[i][3]*B[3][j] end end return C end
  local P=mul(mul({{1,0,0},{0,ca,sa},{0,-sa,ca}},{{cb,0,-sb},{0,1,0},{sb,0,cb}}),{{cg,sg,0},{-sg,cg,0},{0,0,1}})
  local v = {name=name, nav={}, h={}, w=V(0,0,0),
             R={m11=P[1][1],m12=P[1][2],m13=P[1][3],m21=P[2][1],m22=P[2][2],m23=P[2][3],m31=P[3][1],m32=P[3][2],m33=P[3][3]},
             st={rpos=V(5525277,1416264,3667097), rvel=V(-3466,-2720,6274)}}
  function v:get_handle() return self.h end
  function v:defset_status(t)
    assert(t.version==1 or t.version==2, "bad status version")
    assert(t.rbody==handles.Earth or t.rbody==handles.Moon, "bad rbody")
    if t.version==2 and t.status==1 then           -- landed
      assert(t.surf_lng and t.surf_lat and t.surf_hdg, "landed status needs surf_lng/lat/hdg")
      self.landed=true; return
    end
    assert(t.rpos and t.rvel, "bad status table")
    self.st=t
  end
  function v:get_status(ver) return {rpos=self.st.rpos, rvel=self.st.rvel} end
  function v:get_rotationmatrix() return self.R end
  function v:get_surfaceelevation() return 120 end
  function v:get_flightstatus() return self.landed and 1 or 0 end
  function v:get_altitude(mode) return 1000 end
  function v:get_groundcontact() return false end
  function v:Gear(a) self.gear=a end
  function v:get_globalorientation() return V(0,0,0) end
  function v:get_angvel() return self.w end
  function v:get_globalvel() local w=self.st.rvel; return V(w.x,w.y,w.z) end
  -- Real Orbiter 2024 bugs: set_rotationmatrix fails the type check;
  -- set_globalorientation only lasts one frame (so: no effect here)
  function v:set_rotationmatrix(m) error("set_rotationmatrix: argument 1: invalid type (expec") end
  function v:set_globalorientation(e) assert(e.x and e.y and e.z, "expected vector") end
  function v:set_angvel(w) assert(w.x); self.w=V(w.x,w.y,w.z) end
  -- integrate attitude: R = R * Rot(w dt), w in the vessel frame.
  -- MOCK_SIGN=-1 simulates the opposite rotation sign convention.
  function v:step(dt)
    local s = tonumber(os.getenv('MOCK_SIGN') or '1')
    local w = self.w; local th = math.sqrt(w.x^2+w.y^2+w.z^2)*dt
    if th < 1e-12 then return end
    local k = V(s*w.x*dt/th, s*w.y*dt/th, s*w.z*dt/th)
    local c, sn, C = math.cos(th), math.sin(th), 1-math.cos(th)
    local M = {{c+k.x*k.x*C, k.x*k.y*C-k.z*sn, k.x*k.z*C+k.y*sn},
               {k.y*k.x*C+k.z*sn, c+k.y*k.y*C, k.y*k.z*C-k.x*sn},
               {k.z*k.x*C-k.y*sn, k.z*k.y*C+k.x*sn, c+k.z*k.z*C}}
    local R = self.R
    local A = {{R.m11,R.m12,R.m13},{R.m21,R.m22,R.m23},{R.m31,R.m32,R.m33}}
    local P = {}
    for i=1,3 do P[i]={} for j=1,3 do P[i][j]=A[i][1]*M[1][j]+A[i][2]*M[2][j]+A[i][3]*M[3][j] end end
    self.R={m11=P[1][1],m12=P[1][2],m13=P[1][3],m21=P[2][1],m22=P[2][2],m23=P[2][3],m31=P[3][1],m32=P[3][2],m33=P[3][3]}
  end
  function v:set_thrustergrouplevel(g,l) end
  function v:get_navmode(m) return self.nav[m]==true end
  function v:set_navmode(m,on) if on==nil then on=true end self.nav[m]=on end
  function v:get_globalpos()
    local p=self.st.rpos; return V(p.x+EPOS.x,p.y+EPOS.y,p.z+EPOS.z)
  end
  return v
end
local vessels = {['Astron-DG']=mkvessel('Astron-DG'), ISS=mkvessel('ISS')}
vessel = {get_interface=function(n) return assert(vessels[n],"no vessel "..n) end}

local function note()
  local n={}
  function n:set_pos(...) end function n:set_colour(c) assert(c.r) end
  function n:set_size(s) assert(type(s)=='number') end
  function n:set_text(t) self.text=t end
  return n
end
local notes={}
oapi = {
  get_objhandle=function(n) handles[n]=handles[n] or {}; return handles[n] end,
  create_annotation=function() local n=note(); notes[#notes+1]=n; return n end,
  get_size=function(h) return EARTH_R end,
  get_mass=function(h) return EARTH_M end,
  get_globalvel=function(h) return V(0,0,0) end,
  get_globalpos=function(h)
    if h==handles.Earth then return V(EPOS.x,EPOS.y,EPOS.z)
    elseif h==handles.Moon then return V(EPOS.x+3e8,EPOS.y+2e8,EPOS.z)
    else return V(0,0,0) end end,
  equ_to_global=function(h,t)
    assert(t.lng and t.lat and t.rad)
    local c=math.cos(t.lat)
    -- left-handed: y = north pole
    return V(EPOS.x+t.rad*c*math.cos(t.lng+ROT), EPOS.y+t.rad*math.sin(t.lat), EPOS.z+t.rad*c*math.sin(t.lng+ROT))
  end,
  global_to_equ=function(h,p)
    local x,y,z=p.x-EPOS.x,p.y-EPOS.y,p.z-EPOS.z
    local r=math.sqrt(x*x+y*y+z*z)
    return {lng=math.atan2(z,x)-ROT, lat=math.asin(y/r), rad=r}
  end,
  set_cameratarget=function(h,m) assert(h and m==1) end,
  set_cameramode=function(t) assert(t.mode=='track' and t.trackmode and t.reldist) end,
  set_cameraaperture=function(a) assert(a>0 and a<PI/2) end,
  set_pause=function(b) end, set_tacc=function(x) end,
  set_simmjd=function(m, pmode) simmjd=m; L("set_simmjd "..m.." pmode "..tostring(pmode)) end,
  set_focusobject=function(h) end,
  get_systime=function() return systime end,
  get_simmjd=function() return simmjd end,
  get_cameraglobalpos=function() local p=vessels['Astron-DG']:get_globalpos(); return V(p.x-60,p.y+20,p.z) end,
  get_cameraglobaldir=function() return V(1,-0.3,0) end,
  get_cameraaperture=function() return 28*RAD end,
  get_viewport_size=function() return {w=1920,h=1080,bpp=32} end,
  set_maininfovisibilitymode=function(m) assert(m<=2) end,
  set_mainmenuvisibilitymode=function(m) assert(m<=2) end,
}

-- Scripted "button presses": frame -> {navmode, label}
local presses = {
  [210]={NAVMODE.RETROGRADE,'LAND (in phase 1: should be ignored)'},
  [211]={NAVMODE.PROGRADE,'GO right after ignored LAND'},
  [212]={NAVMODE.NORMAL,'RESET within cooldown (should be ignored)'},
  [260]={NAVMODE.RETROGRADE,'LAND'},
  [300]={NAVMODE.NORMAL,'RESET'},
}
local CHECK_FRAME = 200   -- 10 s at 20 fps: attitude hold should have converged
local function phase_text() return (notes[1].text or ''):match('^ASTRON Sim %- Mission %d') or '?' end

proc = {skip=function()
  frame=frame+1; systime=systime+0.05   -- 20 fps
  for _, ves in pairs(vessels) do ves:step(0.05) end
  if frame % 40 == 0 and frame <= CHECK_FRAME and notes[2] then
    L(string.format("frame %d debug: %s", frame, (notes[2].text or ''):gsub('\n', ' | ')))
  end
  local p=presses[frame]
  if p then L(string.format("frame %d: press %s", frame, p[2])); vessels['Astron-DG']:set_navmode(p[1], true) end
  if presses[frame-1] then
    L(string.format("   -> screen shows: %s   (nav mode still on: %s)", phase_text(),
      tostring(vessels['Astron-DG']:get_navmode(presses[frame-1][1]))))
  end
  if frame==CHECK_FRAME then
    -- geometry checks after placement + attitude hold
    local dg, iss = vessels['Astron-DG'], vessels.ISS
    local function len(a) return math.sqrt(a.x^2+a.y^2+a.z^2) end
    local r=len(dg.st.rpos); local v=len(dg.st.rvel)
    L(string.format("DG alt %.1f km, speed %.1f m/s (circular %.1f)", (r-EARTH_R)/1e3, v, math.sqrt(GGRAV*EARTH_M/r)))
    local d=V(iss.st.rpos.x-dg.st.rpos.x, iss.st.rpos.y-dg.st.rpos.y, iss.st.rpos.z-dg.st.rpos.z)
    L(string.format("ISS distance from DG %.1f m (expect ~253)", len(d)))
    local R=dg.R
    local det=R.m11*(R.m22*R.m33-R.m23*R.m32)-R.m12*(R.m21*R.m33-R.m23*R.m31)+R.m13*(R.m21*R.m32-R.m22*R.m31)
    L(string.format("rotation matrix det %.6f (expect 1)", det))
    local fwd=V(R.m13,R.m23,R.m33); local vv=dg.st.rvel
    L(string.format("nose vs velocity cos %.6f (expect 1)", (fwd.x*vv.x+fwd.y*vv.y+fwd.z*vv.z)/v))
    local upv=V(R.m12,R.m22,R.m32); local rp=dg.st.rpos
    L(string.format("roof vs away-from-Earth cos %.6f (expect 1)", (upv.x*rp.x+upv.y*rp.y+upv.z*rp.z)/r))
    local eq=oapi.global_to_equ(nil, dg:get_globalpos())
    L(string.format("DG at lat %.2f lng %.2f (expect 24, 113)", eq.lat*DEG, eq.lng*DEG))
    L("debug line: "..((notes[2] and notes[2].text) or 'none (DEBUG off)'))
  end
  if frame>=320 then error("END_OF_TEST", 0) end
end}

local ok, err = pcall(dofile, arg[1])
if err=="END_OF_TEST" then print("\nDRY RUN FINISHED OK - final screen: "..phase_text())
else print("\nSCRIPT ERROR: "..tostring(err)); os.exit(1) end
