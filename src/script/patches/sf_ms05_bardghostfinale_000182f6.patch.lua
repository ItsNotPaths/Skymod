-- pex: fragment_4 e6f08d6d
-- The finale faded the bard out (0.1 s) and then turned off the mist and the beam. Now OnTick in
-- Fading waits for the ghost's fade before the two activations.
local rt = require('skymod.rt')

return function(C)
	C.__vars.ghost = rt.form("dunDeadMensBardGhostScript")
	C.__vars.TickRate = rt.float(0.05)
	local Fading = rt.state(C, "Fading")

	function C:Fragment_4()
		if self:GetState() == "Fading" then return end
		self.ghost = self.Bard:GetActorRef()
		if self.ghost then self.ghost:FadeOut() end
		self:GotoState("Fading")
	end

	function Fading:OnTick()
		if self.ghost and self.ghost.fading ~= nil then return end
		self:GotoState("")
		local player = rt.static("Game", "GetPlayer")
		local ref = self.BardScene10MistOffMarker:GetReference()
		if ref then ref:Activate(player) end
		ref = self.BardScene10BeamOffMarker:GetReference()
		if ref then ref:Activate(player) end
	end
end
