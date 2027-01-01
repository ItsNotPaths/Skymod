-- pex: appear 737beb15
-- pex: disappear 4a95c0b2
-- pex: onload ebc83649
-- pex: onupdate 897a4a94
-- LE: Appear waits 2 s, Disappear 0.5 s, and OnUpdate spins a crossfade poll while Appeared.
-- Each wait is a timer and the poll is OnTick, all in the Active state, left when all three end.
-- OnLoad needs no change: it calls Appear, which now returns at once.
local rt = require('skymod.rt')
local world = require('skymod.world')

local CROSSFADE_DISTANCE = 1500

return function(C)
	local split_tick = C.__fn.ontick -- this class's S6 split waits; an OnTick here must run them
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.appearing = rt.bool(false)
	C.__vars.appearT = rt.timer(0.0)
	C.__vars.disappearing = rt.bool(false)
	C.__vars.disappearT = rt.timer(0.0)
	C.__vars.crossFading = rt.bool(false)
	C.__vars.crossFaded = rt.bool(false)
	local Active = rt.state(C, "Active")

	local function trace(self, s) world.Debug.Trace(tostring(self) .. s) end

	function C:Appear(MoveToAppearAtRef, UseIMOD)
		if self.appearing then return end
		trace(self, "Appear()")
		self.Appeared = true
		if MoveToAppearAtRef and self.AppearAtRef then
			world.ObjectReference.MoveTo(self, self.AppearAtRef, 200)
		end
		if world.ObjectReference.IsDisabled(self) then
			world.ObjectReference.Enable(self, true)
		end
		world.Actor.SetAlpha(self, 0)
		world.ObjectReference.PlaceAtMe(self, self.DLC2MiraakTeleportExp)
		if UseIMOD then
			world.Form.RegisterForSingleUpdate(self, 0.001)
		end
		trace(self, "Waiting...")
		self.appearing = true
		self.appearT = 2.0
		self:GotoState("Active")
	end

	function C:Disappear()
		if self.disappearing then return end
		self.Appeared = false
		world.ObjectReference.PlaceAtMe(self, self.DLC2MiraakTeleportReturnExp)
		world.EffectShader.Play(self.DLC2MiraakTeleportReturnFXS, self)
		self.disappearing = true
		self.disappearT = 0.5
		self:GotoState("Active")
	end

	function C:OnUpdate()
		if self.crossFading then return end
		self.crossFading = true
		self.crossFaded = false
		self:GotoState("Active")
		self:OnTick()
	end

	local function crossfade_poll(self)
		if not self.Appeared then
			self.crossFading = false
			return
		end
		local near = world.ObjectReference.GetDistance(self, world.Game.GetPlayer()) <= CROSSFADE_DISTANCE
		if near and not self.crossFaded then
			self.crossFaded = true
			world.ImageSpaceModifier.ApplyCrossFade(self.DLC2MiraakTeleportIMODStatic, 3)
		elseif not near and self.crossFaded then
			self.crossFaded = false
			world.ImageSpaceModifier.RemoveCrossFade(3)
		end
	end

	function Active:OnTick()
		if split_tick then split_tick(self) end
		if self.appearing and self.appearT <= 0 then
			self.appearing = false
			world.Actor.SetAlpha(self, 1, true)
			world.EffectShader.Play(self.DLC2MiraakTeleportStartFXS, self)
			trace(self, "setAlpha(1, true)")
		end
		if self.disappearing and self.disappearT <= 0 then
			self.disappearing = false
			world.ImageSpaceModifier.RemoveCrossFade(3)
			world.Actor.SetAlpha(self, 0, true)
			world.ObjectReference.Disable(self, true)
			if self.DisappearToRef then
				world.ObjectReference.MoveTo(self, self.DisappearToRef)
			end
		end
		if self.crossFading then crossfade_poll(self) end
		if not (self.appearing or self.disappearing or self.crossFading) then
			self:GotoState("")
		end
	end
end
