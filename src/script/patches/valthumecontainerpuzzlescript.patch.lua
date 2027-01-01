-- pex: onactivate 2efc4e88
-- Placing a part asked which container it filled; the pick set that container's flag, removed the
-- part, and checked whether all three were placed right (arming a 1 s wait already split into
-- this class's own OnTick). The event now asks; OnTick reads the pick and runs the same check.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	function C:OnActivate(triggerRef)
		if self.asking or self.vars["onactivate.t"] ~= nil then return end -- a call while it waits is dropped
		self.mainscript = rt.cast(self.controllerScript, "valthumeControllerScript")
		self.asking = true
		world.Message.Show(self.urnMessage)
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if not self.asking then return end
		local button = world.Message.Answer(self.urnMessage)
		if button < 0 then return world.Message.Show(self.urnMessage) end
		self.asking = false
		local m = self.mainscript
		if self.ContainerEyes then
			rt.set(m, "eyesmain", (button == 3) and 2 or 1)
		elseif self.ContainerHeart then
			rt.set(m, "heartmain", (button == 2) and 2 or 1)
		elseif self.ContainerBrain then
			rt.set(m, "brainmain", (button == 1) and 2 or 1)
		end
		self:removepart(button)
		if not self:playerPlacedAll() then return end
		if rt.get(m, "eyesmain") == 2 and rt.get(m, "brainmain") == 2 and rt.get(m, "heartmain") == 2 then
			world.ObjectReference.Disable(rt.get(m, "brainContainer"), false)
			world.ObjectReference.Disable(rt.get(m, "eyesContainer"), false)
			world.ObjectReference.Disable(rt.get(m, "heartContainer"), false)
			world.ObjectReference.Enable(rt.get(m, "containerFire1"), false)
			world.ObjectReference.Enable(rt.get(m, "containerFire2"), false)
			world.ObjectReference.Enable(rt.get(m, "containerFire3"), false)
			world.ObjectReference.Activate(rt.get(m, "puzzledoor"), rt.get(m, "puzzledooractivator"), false)
			self.vars["onactivate.t"] = 1.0
		elseif rt.get(m, "eyesmain") ~= 0 or rt.get(m, "brainmain") ~= 0 or rt.get(m, "heartmain") ~= 0 then
			self:returnitems()
		end
	end
end
