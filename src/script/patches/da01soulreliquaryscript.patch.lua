-- pex: onactivate c78fd9cd
-- Using the reliquary read the pick from Show at once, then branched on which soul the player
-- held. The event now asks; OnTick reads the answer and runs the matching branch. MyQuest (a cast
-- of DA01, live across the ask) becomes a field.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)
	C.__vars.MyQuest = rt.form("da01questscript")

	local function player() return world.Game.GetPlayer() end

	function C:OnActivate(akActionRef)
		self.MyQuest = self.DA01
		if self.ReliquaryUsed ~= 0 then return end
		self.asking = true
		world.Message.Show(self.DA01ReliquaryMessage)
	end

	function C:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.DA01ReliquaryMessage)
		if choice < 0 then return world.Message.Show(self.DA01ReliquaryMessage) end
		self.asking = false
		self.ButtonPressed = choice
		if choice == 1 then
			if world.ObjectReference.GetItemCount(player(), self.DA01LightofAzura) == 1 then
				world.ObjectReference.RemoveItem(player(), self.DA01LightofAzura, 1, false, nil)
				world.Message.Show(self.DA01LightMessageSuccess)
				rt.set(self.MyQuest, "StarCleansed", 1)
				world.ObjectReference.MoveTo(player(), self.DA01ReturnFromStar)
				rt.call(self.AzuraVoice, "TryToMoveTo", world.ReferenceAlias.GetReference(self.Bavyna))
				world.Quest.SetObjectiveCompleted(self.DA01, 60, true)
				self.ReliquaryUsed = 1
			elseif world.ObjectReference.GetItemCount(player(), self.DA01LightofAzura) == 0 then
				world.Message.Show(self.DA01LightMessageFail)
			end
		elseif choice == 2 then
			if world.ObjectReference.GetItemCount(player(), self.DA01MalynsBlackSoul) == 1 then
				world.Message.Show(self.DA01BlackSoulSuccess)
				rt.set(self.MyQuest, "StarCorrupted", 1)
				world.ObjectReference.MoveTo(player(), self.DA01ReturnFromStar)
				rt.call(self.AzuraVoice, "TryToMoveTo", world.ReferenceAlias.GetReference(self.Bavyna))
				world.Quest.SetObjectiveCompleted(self.DA01, 60, true)
				self.ReliquaryUsed = 1
			elseif world.ObjectReference.GetItemCount(player(), self.DA01MalynsBlackSoul) == 0 then
				world.Message.Show(self.DA01BlackSoulFail)
			end
		end
	end
end
