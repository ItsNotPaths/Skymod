-- pex: ondeath 4e411f15
-- The Bloodskal boss's death opened the exit portcullis and, once it had opened, the entrance.
-- Now OnTick in Opening waits while the exit animates.
local rt = require('skymod.rt')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Opening = rt.state(C, "Opening")

	function C:OnDeath(akKiller)
		if self.killedOnce then return end
		self.killedOnce = true
		self.ExitDoor = self.DLC2BloodskalBossExitPortullis
		self.EntranceDoor = self.DLC2BloodskalBossEntrancePortcullis
		if self.ExitDoor then rt.call(self.ExitDoor, "SetOpen", true) end
		self:GotoState("Opening")
	end

	function Opening:OnTick()
		if self.ExitDoor and rt.get(self.ExitDoor, "isAnimating") then return end
		self:GotoState("")
		if self.EntranceDoor then rt.call(self.EntranceDoor, "SetOpen", true) end
	end
end
