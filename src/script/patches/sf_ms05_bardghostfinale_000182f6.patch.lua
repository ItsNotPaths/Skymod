-- pex: fragment_4 e6f08d6d
-- The finale faded the bard out (0.1 s) and then turned off the mist and the beam. Now OnTick in
-- Fading waits for the ghost's fade before the two activations.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.ghost = rt.form("dunDeadMensBardGhostScript")
	C.__vars.TickRate = rt.float(0.05)
	local Fading = rt.state(C, "Fading")

	function C:Fragment_4()
		if self:GetState() == "Fading" then return end
		self.ghost = world.ReferenceAlias.GetReference(self.Bard)
		if self.ghost then rt.call(self.ghost, "FadeOut") end
		self:GotoState("Fading")
	end

	function Fading:OnTick()
		if self.ghost and rt.cast(self.ghost, "dunDeadMensBardGhostScript").fading ~= nil then return end
		self:GotoState("")
		local player = world.Game.GetPlayer()
		local ref = world.ReferenceAlias.GetReference(self.BardScene10MistOffMarker)
		if ref then world.ObjectReference.Activate(ref, player) end
		ref = world.ReferenceAlias.GetReference(self.BardScene10BeamOffMarker)
		if ref then world.ObjectReference.Activate(ref, player) end
	end
end
