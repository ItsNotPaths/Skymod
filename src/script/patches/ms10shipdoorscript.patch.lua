-- pex: default.onactivate 2f5fea81
-- At quest stage 41 the ship door asked to set sail; button 0 called SetSail on the owning
-- quest. OnTick reads the pick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	function C:OnActivate(akActivator)
		if akActivator ~= world.Game.GetPlayer() then return end
		if world.Quest.GetCurrentStageID(world.Alias.GetOwningQuest(self)) ~= 41 then return end
		self.asking = true
		world.Message.Show(self.SureYouWantTo)
	end

	function C:OnTick()
		if not self.asking then return end
		local response = world.Message.Answer(self.SureYouWantTo)
		if response < 0 then return world.Message.Show(self.SureYouWantTo) end
		self.asking = false
		if response ~= 0 then return end
		rt.call(rt.cast(world.Alias.GetOwningQuest(self), "MS10QuestScript"), "SetSail")
	end
end
