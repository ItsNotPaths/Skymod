-- pex: default.onactivate 4043c7a1
-- Cutting the root with the right weapon asked to confirm; button 0 opened it once, disabling
-- the sap and nudging Maurice's dialogue. Without the weapon it just showed CantCutMessage. OnTick
-- reads the pick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	function C:OnActivate(akActionRef)
		if world.ObjectReference.GetItemCount(world.Game.GetPlayer(), self.ItemNeededToCut) <= 0 then
			return world.Message.Show(self.CantCutMessage)
		end
		self.asking = true
		world.Message.Show(self.CutChoiceMessage)
	end

	function C:OnTick()
		if not self.asking then return end
		local response = world.Message.Answer(self.CutChoiceMessage)
		if response < 0 then return world.Message.Show(self.CutChoiceMessage) end
		self.asking = false
		if response ~= 0 then return end
		local t03script = rt.cast(self.T03, "T03QuestScript")
		if t03script.RootOpened then return end
		t03script.RootOpened = true
		rt.call(self.Sap, "TryToEnable")
		t03script.MauriceShouldAdmonish = true
		t03script.MauriceShouldIntro = false
		world.ObjectReference.Disable(self, false)
	end
end
