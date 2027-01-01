-- pex: normal.onactivate fd211bfa
-- pex: sabotage.onactivate ec323c78
-- Activation started the mill and waited for the log's animation before damaging the log (and,
-- sabotaged, the sash). Now OnTick polls the log's animation; `log_anim` is the one running.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.log_anim = rt.string("")
	C.__vars.TickRate = rt.float(0.1)
	local Normal, Sabotage = rt.state(C, "Normal"), rt.state(C, "Sabotage")

	function Normal:OnActivate(triggerRef)
		if self.log_anim ~= "" then return end
		world.ObjectReference.PlayAnimation(self, "PullUp")
		world.ObjectReference.PlayAnimation(self.Saw, "activate")
		world.ObjectReference.PlayAnimation(self.Sash, "activate")
		world.ObjectReference.PlayAnimation(self.Log, "activate")
		self.log_anim = "activate"
	end

	function Sabotage:OnActivate(triggerRef)
		if self.log_anim ~= "" then return end
		world.ObjectReference.PlayAnimation(self, "FullPush")
		world.ObjectReference.PlayAnimation(self.Saw, "jam")
		world.ObjectReference.PlayAnimation(self.Sash, "jam")
		world.ObjectReference.PlayAnimation(self.Log, "jam")
		self.log_anim = "jam"
	end

	function C:OnTick()
		if self.log_anim == "" or world.ObjectReference.IsAnimRunning(self.Log, self.log_anim) then return end
		local jammed = self.log_anim == "jam"
		self.log_anim = ""
		if jammed then
			world.ObjectReference.DamageObject(self.Log, 50.0)
			world.ObjectReference.DamageObject(self.Sash, 100.0)
		else
			world.ObjectReference.DamageObject(self.Log, 100.0)
		end
	end
end
