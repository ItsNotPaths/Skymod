-- pex: fragment_8 ca1ddcaf
-- Fragment_8 reopened and cycled the radiant quests after CompleteStoryQuest returned. That call
-- now returns at once, so the reopen waits in state "Completing" until C00's `endingStory` is nil.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Completing = rt.state(C, "Completing")

	local function central(self) return rt.cast(rt.cast(self, "C02QuestScript").CentralQuest, "CompanionsHousekeepingScript") end

	function C:Fragment_8()
		if self:GetState() == "Completing" then return end
		local c00 = central(self)
		world.Quest.SetCurrentStageID(self.C01, 200)
		world.Actor.ModFactionRank(world.Game.GetPlayer(), c00.CompanionsFaction, 1)
		rt.call(c00, "UnShutup", world.ReferenceAlias.GetReference(self.Alias_Questgiver))
		rt.call(self.Alias_Kodlak, "TryToEvaluatePackage")
		self:GotoState("Completing")
		rt.call(c00, "CompleteStoryQuest", rt.cast(self, "C02QuestScript"))
		self:OnTick()
	end

	function Completing:OnTick()
		local c00 = central(self)
		if c00.endingStory then return end
		self:GotoState("")
		rt.call(c00, "ReOpenAllRadiantQuests")
		rt.call(c00, "CycleRadiantQuests")
	end
end
