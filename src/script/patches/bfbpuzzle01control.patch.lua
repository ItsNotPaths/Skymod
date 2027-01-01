-- pex: doorordarts bffd4ee7
-- pex: pulledposition.onactivate ab372e86
-- pex: pushedposition.onactivate 6addc1de
-- A pull checked the pillars (the door, or 1 s then the dart traps); for the player it then moved
-- the lever and waited for its end event. Now a timer holds the dart delay and the event sets the
-- position; `to_state` is the position the lever is moving to.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.to_state = rt.string("")
	C.__vars.animate = rt.bool(false) -- the player pulled: the lever moves
	C.__vars.darts = rt.timer_off()
	C.__vars.TickRate = rt.float(0.1)
	local Busy = rt.state(C, "busy")
	local MOVE = { pushedPosition = { "FullPush", "FullPushedUp" }, pulledPosition = { "FullPull", "FullPulledDown" } }

	local function settle(self)
		if not self.animate then
			local to = self.to_state
			self.to_state = ""
			return self:GotoState(to)
		end
		local m = MOVE[self.to_state]
		world.Form.RegisterForAnimationEvent(self, self, m[2])
		world.ObjectReference.PlayAnimation(self, m[1])
	end

	-- returns true when the dart delay started; the rest waits for it
	function C:doorOrDarts()
		if self.numPillarsSolved ~= self.PillarCount then
			self.darts = 1.0
			return true
		end
		self.puzzleSolved = true
		world.ObjectReference.Activate(self.refActOnSuccess01, self.puzzleDoorActivator)
		local openState = world.ObjectReference.GetOpenState(self.refActOnSuccess01)
		self.doorOpened = openState == 1 or openState == 2
		return false
	end

	local function pull(self, triggerRef, to)
		self:GotoState("busy")
		self.to_state = to
		self.animate = rt.cast(triggerRef, "Actor") == world.Game.GetPlayer()
		if not self:doorOrDarts() then settle(self) end
	end

	rt.state(C, "pulledPosition").OnActivate = function(self, triggerRef) pull(self, triggerRef, "pushedPosition") end
	rt.state(C, "pushedPosition").OnActivate = function(self, triggerRef) pull(self, triggerRef, "pulledPosition") end

	function Busy:OnTick()
		if self.darts == nil or self.darts > 0 then return end
		self.darts = nil
		self.puzzleSolved = false
		for i = 1, 4 do world.ObjectReference.Activate(self["refActOnFailure0" .. i], self) end
		settle(self)
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		local m = MOVE[self.to_state]
		if akSource ~= self or not m or asEventName ~= m[2] then return end
		local to = self.to_state
		self.to_state = ""
		self:GotoState(to)
	end
end
