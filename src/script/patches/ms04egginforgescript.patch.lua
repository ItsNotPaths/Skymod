-- pex: onactivate 7bc5693b
-- Choosing an egg-in-forge option read the pick from Show at once. The event now asks; OnTick
-- reads the answer and sets the matching stage.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	local function player() return world.Game.GetPlayer() end

	function C:OnActivate(akActionRef)
		if akActionRef ~= player() then return end
		if world.Quest.GetCurrentStageID(world.Alias.GetOwningQuest(self)) < 160 then return end
		self.asking = true
		world.Message.Show(self.EggChoiceMessage)
	end

	function C:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.EggChoiceMessage)
		if choice < 0 then return world.Message.Show(self.EggChoiceMessage) end
		self.asking = false
		self.Choice = choice
		if choice == 1 then
			world.Quest.SetCurrentStageID(world.Alias.GetOwningQuest(self), 170)
		elseif choice == 2 then
			world.Quest.SetCurrentStageID(world.Alias.GetOwningQuest(self), 175)
		end
	end
end
