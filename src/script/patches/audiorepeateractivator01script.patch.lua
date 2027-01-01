-- pex: oncellattach d7681b40
-- OnCellAttach played the sound, then waited RandomFloat(delayMin, delayMax), while bRunning and
-- loaded. The loop is now OnTick in the running state, on a timer.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local split_tick = C.__fn.ontick -- this class's S6 split waits; an OnTick here must run them
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.delayT = rt.timer(0.0)
	local Running = rt.state(C, "Running")

	function C:OnCellAttach()
		self.bRunning = true
		self.delayT = 0.0
		self:GotoState("Running")
		self:OnTick()
	end

	function Running:OnTick()
		if split_tick then split_tick(self) end
		if self.delayT > 0 then return end
		if not (self.bRunning and world.ObjectReference.Is3DLoaded(self)) then return self:GotoState("") end
		world.Sound.Play(self.SoundDescriptor, self)
		self.delayT = self.delayT + world.Utility.RandomFloat(self.delayMin, self.delayMax)
	end
end
