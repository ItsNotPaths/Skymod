-- pex: waitingtobeopened.onopen 336a8c5a
-- OnOpen removed each present prisoner from the faction, waited 0.1s, then evaluated its package,
-- one prisoner at a time. Now a walking index plus one timer; each tick finishes the previous
-- prisoner's EvaluatePackage and starts the next one's RemoveFromFaction in the same step.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.t = rt.timer(0.0)
	C.__vars.pi = rt.int(-1) -- prisoners walked so far; -1: no walk under way
	C.__vars.evaluating = rt.form("Actor") -- the prisoner whose EvaluatePackage is due after its 0.1 s
	local Waiting = rt.state(C, "WaitingToBeOpened")

	local PRISONERS = { "prisoner01", "prisoner02", "prisoner03", "prisoner04", "prisoner05", "prisoner06", "prisonerlink" }

	function Waiting:OnOpen(triggerRef)
		if self.pi >= 0 then return end -- a second open during the walk is dropped
		self.pi, self.t = 0, 0
		self:OnTick()
	end

	function Waiting:OnTick()
		if self.pi < 0 or self.t > 0 then return end
		if self.evaluating then
			world.Actor.EvaluatePackage(self.evaluating)
			self.evaluating = nil
		end
		while self.pi < #PRISONERS do
			self.pi = self.pi + 1
			local p = rt.cast(self[PRISONERS[self.pi]], "actor")
			if p then
				world.Actor.RemoveFromFaction(p, self.dunprisonerfaction)
				self.evaluating = p
				self.t = self.t + 0.1
				return
			end
		end
		self.pi = -1
		self:GotoState("AlreadyOpened")
	end
end
