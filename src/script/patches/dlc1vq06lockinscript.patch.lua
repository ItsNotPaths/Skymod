-- pex: ontriggerenter 97bfdc3f
-- OnTriggerEnter locked Serana in once DismissFollower (2 s) returned. It now waits in state
-- "LockingIn" until dfScript leaves "Dismissing", so LockIn's follower count is not cleared after.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local LockingIn = rt.state(C, "LockingIn")

	function C:OnTriggerEnter(akActivator)
		if self:GetState() == "LockingIn" then return end
		local player = world.Game.GetPlayer()
		if akActivator ~= player or world.Quest.GetCurrentStageID(self.DLC1VQ06) ~= 10 then return end
		rt.call(self.Serana, "TryToMoveTo", player)
		local follower = world.ReferenceAlias.GetReference(rt.get(self.dfScript, "pFollowerAlias"))
		self:GotoState("LockingIn")
		if rt.call(rt.get(self.dfScript, "pPlayerFollowerCount"), "GetValueInt") > 0 and follower and follower ~= world.ReferenceAlias.GetReference(self.Serana) then
			rt.call(self.dfScript, "DismissFollower")
		end
		self:OnTick()
	end

	function LockingIn:OnTick()
		if rt.call(self.dfScript, "GetState") == "Dismissing" then return end
		self:GotoState("")
		rt.call(self.MM, "LockIn")
		rt.call(self.MM, "SetHomeMarker", rt.call(self.VampireLine, "GetValueInt") ~= 0 and 2 or 1)
		world.ObjectReference.Delete(self)
	end
end
