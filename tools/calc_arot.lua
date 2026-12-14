-- Compute scenario AROT (degrees) so a vessel at RPOS/RVEL (Earth-relative,
-- from the .scn file) has its nose along the horizontal velocity and its
-- roof away from Earth. Formula from VesselAPI.h (SetGlobalOrientation),
-- confirmed on the PC 20 Nov:  R = Rx(a) Ry(b) Rz(g), columns = local axes,
--   a = atan2(R23, R33), b = -asin(R13), g = atan2(R12, R11)
-- Usage: lua calc_arot.lua  x y z  vx vy vz
local n = {}
for i = 1, 6 do n[i] = assert(tonumber(arg[i]), "need 6 numbers: rpos xyz, rvel xyz") end
local function V(x, y, z) return {x = x, y = y, z = z} end
local function dot(a, b) return a.x*b.x + a.y*b.y + a.z*b.z end
local function scl(a, s) return V(a.x*s, a.y*s, a.z*s) end
local function sub(a, b) return V(a.x-b.x, a.y-b.y, a.z-b.z) end
local function unit(a) return scl(a, 1/math.sqrt(dot(a, a))) end
local function cross(a, b) return V(a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x) end

local up    = unit(V(n[1], n[2], n[3]))
local vel   = V(n[4], n[5], n[6])
local fwd   = unit(sub(vel, scl(up, dot(vel, up))))
local right = cross(up, fwd)
local R11, R12, R13 = right.x, up.x, fwd.x
local R23, R33 = fwd.y, fwd.z
local a = math.atan2(R23, R33)
local b = -math.asin(math.max(-1, math.min(1, R13)))
local g = math.atan2(R12, R11)

-- self-check: rebuild R from the angles, compare the columns
local ca, sa, cb, sb, cg, sg = math.cos(a), math.sin(a), math.cos(b), math.sin(b), math.cos(g), math.sin(g)
local function mul(A, B) local C = {} for i = 1, 3 do C[i] = {} for j = 1, 3 do
	C[i][j] = A[i][1]*B[1][j] + A[i][2]*B[2][j] + A[i][3]*B[3][j] end end return C end
local P = mul(mul({{1,0,0},{0,ca,sa},{0,-sa,ca}}, {{cb,0,-sb},{0,1,0},{sb,0,cb}}), {{cg,sg,0},{-sg,cg,0},{0,0,1}})
local upc  = V(P[1][2], P[2][2], P[3][2])
local fwdc = V(P[1][3], P[2][3], P[3][3])
print(string.format("check roof-up %.6f nose-fwd %.6f (expect 1)", dot(upc, up), dot(fwdc, fwd)))
print(string.format("AROT %.4f %.4f %.4f", a*180/math.pi, b*180/math.pi, g*180/math.pi))
