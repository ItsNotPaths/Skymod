-- pex: waiting.ontriggerenter cd54f98c
-- The first guard through barred the door behind them, waiting until the bar was down, before the
-- guard's Variable06, the link swap and the package. Now the Barring state waits for the bar;
-- `guard` is who went through. Other entries in the meantime still run their faction part.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.guard = rt.form("ObjectReference")
	C.__vars.TickRate = rt.float(0.1)
	local Waiting, Barring = rt.state(C, "Waiting"), rt.state(C, "Barring")

	local function secure(self, alias)
		local a = world.ReferenceAlias.GetReference(alias)
		if not a then return end
		rt.call(a, "AddToFaction", self.SecureAreaFaction)
		world.Actor.SetActorValue(a, "Aggression", 1)
		world.Actor.EvaluatePackage(a)
	end

	local function finish(self, obj)
		if world.ObjectReference.GetLinkedRef(self, self.LinkCustom02) then
			local ref = world.ObjectReference.GetLinkedRef(self, self.LinkCustom03)
			if ref then world.ObjectReference.Enable(ref) end
			world.ObjectReference.Disable(world.ObjectReference.GetLinkedRef(self, self.LinkCustom02))
		end
		local ref = rt.cast(obj, "Actor")
		if ref then world.Actor.EvaluatePackage(ref) end
	end

	local function enter(self, obj)
		local stage = world.Quest.GetCurrentStageID(self.TG06)
		if stage < self.StageMustBeAbove or stage >= self.StageMustBeBelow then return end
		secure(self, self.Actor1)
		secure(self, self.Actor2)
		local bar = rt.cast(world.ObjectReference.GetLinkedRef(self), "DoorBar")
		if bar and not self.activatedLinkedRef then
			self.activatedLinkedRef = true
			rt.call(bar, "SetBarPosition", false)
			self.guard = obj
			self:GotoState("Barring")
			return self:OnTick()
		end
		finish(self, obj)
	end

	Waiting.OnTriggerEnter = enter
	Barring.OnTriggerEnter = enter

	function Barring:OnTick()
		local bar = rt.cast(world.ObjectReference.GetLinkedRef(self), "DoorBar")
		if bar and (bar.lowerWanted or rt.call(bar, "GetState") == "busy") then return end
		world.Actor.SetActorValue(rt.cast(self.guard, "Actor"), "Variable06", 1)
		finish(self, self.guard)
		self:GotoState("Waiting")
	end
end
