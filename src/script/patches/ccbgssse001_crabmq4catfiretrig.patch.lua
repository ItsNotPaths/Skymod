-- pex: ready.onactivate 522611b4
-- OnActivate stayed Busy while the linked catapult's Fire ran. The catapult now returns at once and
-- is Busy until its run ends; this trigger stays Busy until then (OnTick in Busy).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.catapult = rt.form("ccBGSSSE001_CatapultCtrlScript")
	C.__vars.TickRate = rt.float(0.1)
	local Ready, Busy = rt.state(C, "Ready"), rt.state(C, "Busy")

	function Ready:OnActivate(akActionRef)
		self:GotoState("Busy")
		self.catapult = world.ObjectReference.GetLinkedRef(self)
		if self.catapult then rt.call(self.catapult, "Fire", akActionRef) end
		self:OnTick()
	end

	function Busy:OnTick()
		if self.catapult and rt.call(self.catapult, "GetState") == "Busy" then return end
		self.catapult = nil
		self:GotoState("Ready")
	end
end
