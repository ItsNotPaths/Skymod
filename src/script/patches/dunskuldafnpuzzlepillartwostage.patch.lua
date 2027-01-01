-- pex: position01.onactivate 9f6fca49
-- pex: position02.onactivate 1fe6306e
-- pex: position03.onactivate 83b752be
-- pex: rotatepillartostate a2c09c15
-- The pillar turned and waited for Turned0N; the caller then set localState, the control's two
-- solution flags and the new position. The event now does all of it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Busy = rt.state(C, "busy")
	-- after Turned0N: the position reached, and the control's (puzzleSolved, altSolution)
	local AFTER = { { 2, true, false }, { 3, false, false }, { 1, false, true } }

	function C:RotatePillarToState(stateNumber, animEventNumber)
		self:GotoState("busy")
		world.Form.RegisterForAnimationEvent(self, self, "Turned0" .. animEventNumber)
		world.ObjectReference.PlayAnimation(self, "Trigger0" .. animEventNumber)
	end

	for i, a in ipairs(AFTER) do
		rt.state(C, "position0" .. i).OnActivate = function(self, triggerRef)
			self:RotatePillarToState(a[1], i)
		end
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self then return end
		for n = 1, 3 do
			if asEventName == "Turned0" .. n then
				local a = AFTER[n]
				self.localState = a[1]
				rt.set(self.myLinkedRef, "puzzleSolved", a[2])
				rt.set(self.myLinkedRef, "altSolution", a[3])
				return self:GotoState("position0" .. a[1])
			end
		end
	end
end
