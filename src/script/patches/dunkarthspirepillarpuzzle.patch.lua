-- pex: position01.onactivate f64e0d52
-- pex: position02.onactivate 6f673e81
-- pex: position03.onactivate d8721002
-- pex: rotatepillar a69567c5
-- rotatePillar turned the pillar, waited for Turned0N, then opened the drawbridge if all three
-- pillars were set; the caller then set the new position. The event now does both. Once the
-- quest is done the pillar no longer turns and only changes state, as before.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Busy = rt.state(C, "busy")

	function C:rotatePillar(stateNumber, animEventNumber)
		if rt.get(self.mainScript, "questDone") then return end
		self:GotoState("busy")
		self:pillarSet(stateNumber)
		world.Form.RegisterForAnimationEvent(self, self, "Turned0" .. animEventNumber)
		world.ObjectReference.PlayAnimation(self, "Trigger0" .. animEventNumber)
	end

	for i, to in ipairs({ 2, 3, 1 }) do
		rt.state(C, "position0" .. i).OnActivate = function(self, triggerRef)
			if rt.get(self.mainScript, "pillarSolved") then return end
			self:rotatePillar(to, i)
			if self:GetState() ~= "busy" then self:GotoState("position0" .. to) end
		end
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self then return end
		for n = 1, 3 do
			if asEventName == "Turned0" .. n then
				local m = self.mainScript
				if rt.get(m, "pillarAState") == 2 and rt.get(m, "pillarBState") == 2 and rt.get(m, "pillarCState") == 2 then
					rt.set(m, "pillarSolved", true)
					world.ObjectReference.Activate(self.drawBridge, self.controllerScript)
					for _, f in ipairs({ rt.get(m, "flameA"), rt.get(m, "flameB"), rt.get(m, "flameC"), rt.get(m, "flameD") }) do world.ObjectReference.SetAnimationVariableFloat(f, "fToggleBlend", 1) end
				end
				return self:GotoState("position0" .. (n % 3 + 1))
			end
		end
	end
end
