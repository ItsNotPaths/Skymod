-- pex: active.onbeginstate b96c426b
-- A hold plate (stored type 1) waited 0.1 s either side of its self-activate, only to space the
-- steps; they now run in one go, so no plate ticks (see traptriggerbase.patch.lua).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__fn.ontick = nil
	local Active = rt.state(C, "active")

	function Active:onBeginState()
		self:GotoState("DoNothing")
		if self.vars["::storedtriggertype_var"] == 1 then self.vars["::type_var"] = 3 end
		world.ObjectReference.Activate(self, self)
		local sound = self.vars["::triggersound_var"]
		if sound then world.Sound.Play(sound, self) end
		world.ObjectReference.PlayAnimation(self, "Down")
		if self.objectsInTrigger == 0 then
			self:GotoState("Inactive")
			world.ObjectReference.PlayAnimation(self, "Up")
		end
	end
end
