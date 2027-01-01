-- pex: onactivate d3590924
-- Activating an eligible corpse asked to eat it; a yes started 3 s of cannibalism (already split:
-- the class's own OnTick advances the quest stage when that wait is over). The event now asks;
-- ours reads the pick and arms that same wait.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	local function eligible(self, akActionRef)
		local quest, verulus = world.Alias.GetOwningQuest(self), world.ReferenceAlias.GetReference(self)
		return verulus and world.Actor.IsDead(verulus)
			and world.Quest.GetCurrentStageID(quest) == 60
			and not world.Quest.IsStageDone(quest, 100)
			and akActionRef == world.Game.GetPlayer()
	end

	function C:OnActivate(akActionRef)
		if self.asking or self.vars["onactivate.t"] ~= nil then return end -- a call while it waits is dropped
		if not eligible(self, akActionRef) then return end
		self.asking = true
		world.Message.Show(self.CorpseMessage)
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if not self.asking then return end
		local choice = world.Message.Answer(self.CorpseMessage)
		if choice < 0 then return world.Message.Show(self.CorpseMessage) end
		self.asking = false
		if choice ~= 1 then return end
		world.Actor.StartCannibal(world.Game.GetPlayer(), world.ReferenceAlias.GetReference(self))
		self.vars["onactivate.t"] = 3.0
	end
end
