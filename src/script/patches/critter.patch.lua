-- pex: bellshapetranslatetorefatspeed d4b50ccc
-- pex: kickoffonstart.onupdate fda25bc9
-- pex: placedummymarker d02e79fd
-- pex: placelandingmarker 6dd42b1b
-- pex: splinetranslatetorefatspeed cd634be1
-- pex: translatetorefatspeed 96b5ea6d
-- pex: warptorefandgotostate 241a1c46
-- pex: warptorefnodeandgotostate 81ee10ee
-- The marker polls waited while a marker had no 3D and the critter had. A marker placed at a
-- loaded critter (PlaceAtMe) has its 3D at once here, and MoveToNode / SetPosition keep it, so
-- the polls always pass at once and are gone. The Translate* and WarpTo* functions waited only
-- through PlaceLandingMarker / PlaceDummyMarker and need no change.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Kick = rt.state(C, "KickOffOnStart")

	function Kick:OnUpdate()
		self:GotoState("")
		self.landingMarker = world.ObjectReference.PlaceAtMe(self, self.LandingMarkerForm)
		self.dummyMarker = world.ObjectReference.PlaceAtMe(self, self.LandingMarkerForm)
		self:OnStart()
		world.ObjectReference.Enable(self)
	end

	function C:PlaceLandingMarker(arTarget, asTargetNode)
		local m = self.landingMarker
		if not m then return end
		if asTargetNode ~= "" then return world.ObjectReference.MoveToNode(m, arTarget, asTargetNode) end
		local function R(a, b) return world.Utility.RandomFloat(a, b) end
		world.ObjectReference.SetPosition(m, world.ObjectReference.GetPositionX(arTarget) + R(-self.fPositionVarianceX, self.fPositionVarianceX),
			world.ObjectReference.GetPositionY(arTarget) + R(-self.fPositionVarianceY, self.fPositionVarianceY),
			world.ObjectReference.GetPositionZ(arTarget) + R(self.fPositionVarianceZMin, self.fPositionVarianceZMax))
		world.ObjectReference.SetAngle(m, world.ObjectReference.GetAngleX(arTarget) + R(-self.fAngleVarianceX, self.fAngleVarianceX), world.ObjectReference.GetAngleY(arTarget),
			world.ObjectReference.GetAngleZ(arTarget) + R(-self.fAngleVarianceZ, self.fAngleVarianceZ))
	end

	function C:PlaceDummyMarker(arTarget, asTargetNode)
		if self.dummyMarker then world.ObjectReference.MoveToNode(self.dummyMarker, arTarget, asTargetNode) end
	end
end
