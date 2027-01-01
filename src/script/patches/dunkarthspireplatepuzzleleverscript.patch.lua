-- pex: onactivate 043ae559
-- The lever solved the plate puzzle, pushed and waited for FullPushedUp before lighting the
-- flames. The event now lights them; `pushing` marks the one push.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.pushing = rt.bool(false)

	function C:OnActivate(trigRef)
		if trigRef ~= world.Game.GetPlayer() or self.doOnce then return end
		self.doOnce = true
		rt.set(self.mainScript, "plateSolved", true)
		self.pushing = true
		world.Form.RegisterForAnimationEvent(self, self, "FullPushedUp")
		world.ObjectReference.PlayAnimation(self, "FullPush")
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "FullPushedUp" or not self.pushing then return end
		self.pushing = false
		for _, letter in ipairs({ "A", "B", "C", "D", "E" }) do
			local flame = self["flame" .. letter]
			if flame then world.ObjectReference.SetAnimationVariableFloat(flame, "fToggleBlend", 1) end
		end
	end
end
