-- pex: destroy c67279d8
-- pex: normal.onactivate 8a66b0c9
-- pex: saw 981b882b
-- Destroy and Saw waited for the log's animation before the damage; the caller then left busy.
-- Now OnTick in busy polls the log's animation; `sawing_to` is the state the run ends in. The
-- player's sabotage prompt is answered in OnTick in normal.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.sawing_to = rt.string("")
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.asking = rt.bool(false)
	local Normal, Busy = rt.state(C, "normal"), rt.state(C, "busy")

	local function anim(self) return self.sawing_to == "destroyed" and "jam" or "activate" end

	function C:Destroy()
		world.ObjectReference.PlayAnimation(self, "jam")
		world.ObjectReference.PlayAnimation(self.Sash, "jam")
		world.ObjectReference.PlayAnimation(self.Log, "jam")
		self.sawing_to = "destroyed"
	end

	function C:Saw()
		world.ObjectReference.PlayAnimation(self, "activate")
		world.ObjectReference.PlayAnimation(self.Sash, "activate")
		world.ObjectReference.PlayAnimation(self.Log, "activate")
		self.sawing_to = "normal"
	end

	function Normal:OnActivate(triggerRef)
		if triggerRef == world.Game.GetPlayer() then
			self.asking = true
			world.Message.Show(self.SabatogeMessage)
		else
			self:GotoState("busy")
			self:Saw()
		end
	end

	function Normal:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.SabatogeMessage)
		if choice < 0 then return world.Message.Show(self.SabatogeMessage) end
		self.asking = false
		if choice ~= 1 then return end
		self:GotoState("busy")
		self:Destroy()
	end

	function Busy:OnTick()
		if self.sawing_to == "" or world.ObjectReference.IsAnimRunning(self.Log, anim(self)) then return end
		local to = self.sawing_to
		self.sawing_to = ""
		if to == "destroyed" then
			world.ObjectReference.DamageObject(self.Log, 50.0)
			world.ObjectReference.DamageObject(self.Sash, 100.0)
		else
			world.ObjectReference.DamageObject(self.Log, 100.0)
			self:Repair() -- for now, just reset so the sabotage can still work
		end
		self:GotoState(to)
	end
end
