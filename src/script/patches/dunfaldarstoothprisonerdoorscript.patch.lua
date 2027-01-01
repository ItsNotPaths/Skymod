-- pex: waitingtobeopened.onactivate c95d5f96
-- OnActivate freed each present prisoner in turn, waiting 0.25 s between the faction removal and
-- the package re-evaluation. A step index plus a timer now walk the same list.
local rt = require('skymod.rt')
local world = require('skymod.world')

local PRISONERS = { "Prisoner01", "Prisoner02", "Prisoner03", "Prisoner04",
	"Prisoner05", "Prisoner06", "PrisonerLink" }

return function(C)
	C.__vars.pdIdx = rt.int(0) -- 0 idle, else the index into PRISONERS
	C.__vars.pdT = rt.timer(0.0)
	C.__vars.pdRemoved = rt.bool(false)
	local Waiting = rt.state(C, "WaitingToBeOpened")

	local function advance(self)
		while PRISONERS[self.pdIdx] do
			local p = self[PRISONERS[self.pdIdx]]
			if not p then
				self.pdIdx = self.pdIdx + 1
			elseif not self.pdRemoved then
				local ref = rt.cast(p, "Actor")
				if ref then world.Actor.RemoveFromFaction(ref, self.dunPrisonerFaction) end
				self.pdRemoved = true
				self.pdT = self.pdT + 0.25
				return
			else
				if self.pdT > 0 then return end
				local ref = rt.cast(p, "Actor")
				if ref then world.Actor.EvaluatePackage(ref) end
				self.pdRemoved = false
				self.pdIdx = self.pdIdx + 1
			end
		end
		self.pdIdx = 0
		self:GotoState("AlreadyOpened")
	end

	function Waiting:OnActivate(triggerRef)
		if self.pdIdx > 0 then return end -- a second start is dropped
		self.pdIdx = 1
		self.pdRemoved = false
		self.pdT = 0.0 -- fresh run: pdT idles until the door is activated
		advance(self)
	end

	function Waiting:OnTick() advance(self) end
end
