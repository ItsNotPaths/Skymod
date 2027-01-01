-- pex: fragment_2 53a17270
-- The miners went back to work, Kolskeggr's garrison went back in the war, and the quest stopped
-- once setOwner's reset was done. The stop now waits for CWScript's resettingGarrisons.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.stopOwed = rt.bool(false)
	C.__vars.TickRate = rt.float(0.1)
	local Waiting = rt.state(C, "Waiting")

	function C:Fragment_2()
		if self.stopOwed then return end
		local player = world.Game.GetPlayer()
		world.Quest.SetObjectiveCompleted(self, 20, true)
		world.ObjectReference.AddItem(player, self.FavorRewardGoldLarge)
		local pavo = world.ReferenceAlias.GetReference(self.Alias_Pavo)
		if pavo then world.Actor.SetRelationshipRank(pavo, player, 1) end
		local actor = world.ReferenceAlias.GetReference(self.Alias_Gat)
		if actor then world.Actor.SetRelationshipRank(actor, player, 1) end
		if pavo then rt.call(pavo, "AddToFaction", self.FavorJobsMineOreFaction) end -- Pavo now buys ore
		self.stopOwed = true
		self:GotoState("Waiting")
		rt.call(self.CWQuest, "AddGarrisonBackToWar", self.KolskeggrLocation, 0, false)
		self:OnTick()
	end

	function Waiting:OnTick()
		if self.CWQuest.resettingGarrisons then return end
		self.stopOwed = false
		self:GotoState("")
		world.Quest.Stop(self)
	end
end
