-- pex: initial.onactivate d63e3428
-- The manager spawned reinforcement 1 and waited in its EVPReinforcement loop (until it entered
-- combat or unloaded) before spawning reinforcement 2. EVPReinforcement now returns at once and
-- publishes runEVPLoop; `first` is reinforcement 1, and OnTick in AllDone spawns reinforcement 2
-- once its loop has ended.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.first = rt.form("dunMarkarthWizard_EVPReinforcements")
	C.__vars.TickRate = rt.float(0.5)
	local Initial, AllDone = rt.state(C, "Initial"), rt.state(C, "AllDone")

	local function spawn(self, point, base, slot)
		local a = world.ObjectReference.PlaceActorAtMe(point, base, self.ReinforcementLevelMod, self.ReinforcementEncZone)
		if a then rt.call(a, "AddToFaction", self.SecureAreaFaction) end
		world.ReferenceAlias.ForceRefTo(slot, a)
		local ref = rt.cast(a, "dunMarkarthWizard_EVPReinforcements")
		if ref then rt.call(ref, "EVPReinforcement") end
		if a then world.Actor.EvaluatePackage(a) end
		return a
	end

	function Initial:OnActivate(akactivator)
		self:GotoState("AllDone")
		world.ObjectReference.MoveTo(self.CallerForHelpMarker, akactivator)
		if world.ObjectReference.IsDisabled(self.ReinforcementsEnabledMarker) then return end
		world.ObjectReference.Disable(self.ReinforcementsEnabledMarker)
		if self.SpawnPoint1 then
			self.first = spawn(self, self.SpawnPoint1, self.ReinforcementType1, self.ReinforcementSlot1)
		end
		self:OnTick()
	end

	function AllDone:OnTick()
		if self.first and rt.cast(self.first, "dunMarkarthWizard_EVPReinforcements").runEVPLoop then return end
		self.first = nil
		if self.SpawnPoint2 and world.ReferenceAlias.GetReference(self.ReinforcementSlot2) == nil then
			spawn(self, self.SpawnPoint2, self.ReinforcementType2, self.ReinforcementSlot2)
		end
		self:GotoState("Done")
	end
end
