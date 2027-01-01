-- pex: accepted c35bb2f1
-- Accepted placed the totem and accepted the quest after SwapFollowers (2 s dismissal) returned.
-- That call now returns at once, so the rest waits in state "Swapping" until the dismissal is over.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Swapping = rt.state(C, "Swapping")

	local function parent(self) return rt.cast(self.ParentQuest, "CompanionsHousekeepingScript") end

	function C:Accepted()
		if self:GetState() == "Swapping" then return end
		local actor = world.ReferenceAlias.GetReference(self.Questgiver)
		if actor then world.Actor.SetPlayerTeammate(actor, true) end
		self:GotoState("Swapping")
		rt.call(parent(self), "SwapFollowers")
		self:OnTick()
	end

	function Swapping:OnTick()
		local c00 = parent(self)
		if rt.call(c00.FollowerScript, "GetState") == "Dismissing" then return end
		self:GotoState("")
		local giver = world.ReferenceAlias.GetReference(self.Questgiver)
		if giver then
			world.Actor.RemoveFromFaction(giver, self.IsGuardFaction)
			world.Actor.RemoveFromFaction(giver, self.PotentialFollowerFaction)
		end
		world.ReferenceAlias.ForceRefTo(self.QuestgiverEssentialized, world.ReferenceAlias.GetReference(self.Questgiver))
		local found = c00.TotemsFound
		local t = world.ObjectReference.PlaceAtMe(self.SpawnMarker, found == 0 and self.TotemType1 or found == 1 and self.TotemType2 or self.TotemType3)
		world.ReferenceAlias.ForceRefTo(self.Totem, t)
		local treasure = world.ReferenceAlias.GetReference(self.TreasureMarker)
		if treasure then
			world.ObjectReference.AddItem(treasure, world.ReferenceAlias.GetReference(self.Totem))
			local cell = world.ObjectReference.GetParentCell(treasure)
			if cell then world.Cell.Reset(cell) end
		end
		rt.parent(self, "CR12QuestScript", "Accepted")
		if giver then world.Actor.EvaluatePackage(giver) end
	end
end
