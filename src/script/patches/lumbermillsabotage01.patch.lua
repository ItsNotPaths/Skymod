-- pex: sabotage.onactivate 6bcedef4
-- Sabotage jammed the mill and waited for the log's jam animation before damaging log and sash.
-- Now OnTick polls the log's animation; `jamming` is set while it runs.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.jamming = rt.bool(false)
	C.__vars.TickRate = rt.float(0.1)
	local Sabotage = rt.state(C, "Sabotage")

	function Sabotage:OnActivate(triggerRef)
		if self.jamming then return end
		world.ObjectReference.PlayAnimation(self, "jam")
		world.ObjectReference.PlayAnimation(self.Sash, "jam")
		world.ObjectReference.PlayAnimation(self.Log, "jam")
		self.jamming = true
	end

	function C:OnTick()
		if not self.jamming or world.ObjectReference.IsAnimRunning(self.Log, "jam") then return end
		self.jamming = false
		world.ObjectReference.DamageObject(self.Log, 50.0)
		world.ObjectReference.DamageObject(self.Sash, 100.0)
	end
end
