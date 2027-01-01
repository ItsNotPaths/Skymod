-- pex: waiting.onactivate 8b6cbb3c
-- Solving the puzzle read the pick from Show at once. The event now asks; OnTick reads the answer
-- and finishes the puzzle.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)
	local Waiting = rt.state(C, "waiting")

	local function player() return world.Game.GetPlayer() end

	function Waiting:OnActivate(akActionRef)
		if not (akActionRef == player() and world.Quest.IsStageDone(self.MQ203, 140) == 1) then return end
		if world.Quest.IsStageDone(self.MQ203, 150) ~= 0 then return end
		self.asking = true
		world.Message.Show(self.PuzzleActivatorMessage)
	end

	function Waiting:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.PuzzleActivatorMessage)
		if choice < 0 then return world.Message.Show(self.PuzzleActivatorMessage) end
		self.asking = false
		if choice ~= 0 then return end
		self:GotoState("Finished")
		world.Quest.SetCurrentStageID(self.MQ203, 150)
	end
end
