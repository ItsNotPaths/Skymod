-- pex: waitingforplayer.onactivate 82fa353f
-- Which of two messages fired (holding Malyn's black soul, or not) read its pick at once. The
-- event now asks the right one; OnTick in "waitingForPlayer" reads whichever answer is pending.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.askingBlack = rt.bool(false)
	C.__vars.askingNormal = rt.bool(false)
	local WaitingForPlayer = rt.state(C, "waitingForPlayer")

	local function player() return world.Game.GetPlayer() end

	function WaitingForPlayer:OnActivate(triggerRef)
		if triggerRef ~= player() then return end
		if world.ObjectReference.GetItemCount(player(), self.DA01MalynsBlackSoul) >= 1 then
			self.askingBlack = true
			world.Message.Show(self.DA01PortalofSoulsBlackMessage)
		elseif world.ObjectReference.GetItemCount(player(), self.DA01MalynsBlackSoul) == 0 then
			self.askingNormal = true
			world.Message.Show(self.DA01PortalofSoulsMessage)
		end
	end

	function WaitingForPlayer:OnTick()
		if self.askingBlack then
			local choice = world.Message.Answer(self.DA01PortalofSoulsBlackMessage)
			if choice < 0 then return world.Message.Show(self.DA01PortalofSoulsBlackMessage) end
			self.askingBlack = false
			self.ButtonPressed = choice
			if choice == 0 then
				world.Quest.SetCurrentStageID(self.DA01, 70)
				self:GotoState("hasBeenTriggered")
			elseif choice == 1 then
				world.Quest.SetCurrentStageID(self.DA01, 75)
				self:GotoState("hasBeenTriggered")
			end
		elseif self.askingNormal then
			local choice = world.Message.Answer(self.DA01PortalofSoulsMessage)
			if choice < 0 then return world.Message.Show(self.DA01PortalofSoulsMessage) end
			self.askingNormal = false
			self.ButtonPressed = choice
			if choice == 0 then
				world.Quest.SetCurrentStageID(self.DA01, 70)
				self:GotoState("hasBeenTriggered")
			end
		end
	end
end
