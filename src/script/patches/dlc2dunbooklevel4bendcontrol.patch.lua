-- pex: bend 656e7e52
-- pex: continuebending.onbeginstate dcc5619d
-- bend(0) played Left and waited for "done", then bent left and right forever, each move waiting
-- for doneLeft/doneRight. The other bends only waited for their animation's end, with nothing
-- after. Now the events drive it; `starting` is the first Left before the loop.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.starting = rt.bool(false)
	local Bending = rt.state(C, "ContinueBending")
	local ANIM = { [1] = "Right", [2] = "Left", [3] = "Reset" }

	function C:bend(myBend)
		if myBend ~= 0 then
			local anim = ANIM[myBend]
			if anim then world.ObjectReference.PlayAnimation(self, anim) end
			return
		end
		if self.starting or self.Bending then return end -- a run happens once
		self.starting = true
		world.Form.RegisterForAnimationEvent(self, self, "done")
		world.ObjectReference.PlayAnimation(self, "Left")
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or not self.starting or asEventName ~= "done" then return end
		self.starting = false
		self.Bending = true
		self:GotoState("ContinueBending")
	end

	function Bending:OnBeginState()
		if not self.Bending then return end
		world.Form.RegisterForAnimationEvent(self, self, "doneLeft")
		world.Form.RegisterForAnimationEvent(self, self, "doneRight")
		world.ObjectReference.PlayAnimation(self, "Left")
	end

	function Bending:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or not self.Bending then return end
		if asEventName == "doneLeft" then
			world.ObjectReference.PlayAnimation(self, "Right")
		elseif asEventName == "doneRight" then
			world.ObjectReference.PlayAnimation(self, "Left")
		end
	end
end
