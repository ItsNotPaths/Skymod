-- pex: castlightingbolts 866a7547 f361a77e
-- pex: handlelightning ef6b1b41
-- pex: oncellattach 4fd4a521
-- HandleLightning looped while ShouldCastLightning: wait 8-10 s, then (cell attached) play the
-- pre-strike sound and wait PreStrikeDelay, strike a random point of the linked chain, and
-- interrupt a concentrated spell after a short wait. The loop is now OnTick in the running state.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1) -- divides the default waits
	C.Step = rt.sequence("Waiting", "PreStrike", "Casting")
	C.__vars.step = C.Step.Waiting
	C.__vars.waitT = rt.timer(0.0)
	local Running = rt.state(C, "Running")

	local function attached(ref)
		local cell = ref and world.ObjectReference.GetParentCell(ref)
		return cell and world.Cell.IsAttached(cell)
	end

	-- The top of HandleLightning's loop: ShouldCastLightning is read only here.
	local function next_cycle(self)
		self.step = C.Step.Waiting
		if not self.ShouldCastLightning then return self:GotoState("") end
		self.waitT = self.waitT + world.Utility.RandomFloat(self.WaitForCastMin, self.WaitForCastMax)
	end

	-- The end of CastLightingBolts.
	local function end_cast(self)
		self.ClosestActorToStrikePoint = nil
		self.CurrentCastPoint = 0
		next_cycle(self)
	end

	local function strike(self)
		if not attached(self) then return end_cast(self) end
		self.CurrentCastPoint = world.Utility.RandomInt(1, self.MaxLightningPoints)
		local point = world.ObjectReference.GetNthLinkedRef(self, self.CurrentCastPoint)
		if not (attached(point) and world.ObjectReference.Is3DLoaded(point)) then return end_cast(self) end
		world.Spell.Cast(self.LightningSpell, self, point)
		if not self.forceQuiet then
			self.CloseSoundinstanceID = world.Sound.Play(self.CloseImpactSound, point)
			self.FarSoundinstanceID = world.Sound.Play(self.CloseImpactSound, point)
		end
		if not self.IsConcentratedSpell then return end_cast(self) end
		self.step = C.Step.Casting
		self.waitT = self.waitT + self.TimeBeforeInterruptingConcentratedSpell
	end

	function C:OnCellAttach()
		local first = world.ObjectReference.GetLinkedRef(self)
		self.MaxLightningPoints = first and rt.call(first, "CountLinkedRefChain", nil, 100) or 0
		self.ShouldCastLightning = true
		if self:GetState() == "Running" then return end -- a run happens once
		self.waitT = 0.0
		self:GotoState("Running")
		next_cycle(self)
	end

	function Running:OnTick()
		if self.waitT > 0 then return end
		if self.step == C.Step.Waiting then
			if not attached(self) then return next_cycle(self) end
			if not self.PreStrikeSound then return strike(self) end
			self.PreStrikeSoundInstanceID = world.Sound.Play(self.PreStrikeSound, self)
			self.step = C.Step.PreStrike
			self.waitT = self.waitT + self.PreStrikeDelay
		elseif self.step == C.Step.PreStrike then
			strike(self)
		else
			world.ObjectReference.InterruptCast(self)
			end_cast(self)
		end
	end
end
