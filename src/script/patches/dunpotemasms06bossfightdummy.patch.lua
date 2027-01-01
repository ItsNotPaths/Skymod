-- pex: onload 55b6c808
-- OnLoad ran the whole fight: wait for stage 80, then attack every 8, 6 and 4 s while `phase` (set
-- by the scene) stays ONE, TWO and THREE, raising the dead between phases, then banish Potema on
-- FOUR and wait for her "end" animation event. Now OnTick in the fight state walks the steps.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.05) -- divides every wait
	C.Step = rt.sequence("AwaitFight", "PhaseOne", "RaiseTwo", "PhaseTwo", "RaiseThree", "PhaseThree", "Banishing", "Transition")
	C.__vars.step = C.Step.AwaitFight
	C.__vars.t = rt.timer(0.0)
	local Fight = rt.state(C, "Fight")
	local S = C.Step

	-- One pass of `while phase == name: AttackFunc(); wait(w)`; false once the loop is over.
	local function attack_pass(self, name, w)
		if self.phase ~= name then return false end
		self:AttackFunc()
		self.t = self.t + w
		return true
	end

	local function next_phase(self, blend, step)
		world.ObjectReference.SetAnimationVariableFloat(self.Potema, "fPotemaFightVar", blend)
		world.Spell.Cast(self.BeamAttack, self.Potema, self.TombDoor)
		self.step = step
		self.t = self.t + 0.1
	end

	local function raise_all(self, ...)
		for _, name in ipairs({ ... }) do
			local dead = self[name]
			if dead then world.Spell.Cast(self.raise, dead, dead) end
		end
	end

	local function finish(self)
		world.ObjectReference.Disable(self.Potema)
		world.ObjectReference.Delete(self.Potema)
		self.step = S.AwaitFight
		self:GotoState("")
	end

	function C:OnLoad()
		if self:GetState() == "Fight" then return end -- a run happens once
		self.player = world.Game.GetPlayer()
		self.ActivatorTargetRef = world.ObjectReference.PlaceAtMe(self.player, self.FXEmptyActivator)
		self.PotPosX = world.ObjectReference.GetPositionX(self.Potema)
		self.PotPosY = world.ObjectReference.GetPositionY(self.Potema)
		self.step = S.AwaitFight
		self.t = 0.0
		self:GotoState("Fight")
		self:OnTick()
	end

	function Fight:OnTick()
		if self.t > 0 then return end
		if self.step == S.AwaitFight then
			if not world.Quest.IsStageDone(self.myQuest, 80) then
				self.t = self.t + 3.0
				return
			end
			self:setUpAliases()
			self.phase = "ONE"
			world.ObjectReference.SetAnimationVariableFloat(self.Potema, "fPotemaFightVar", 0.25)
			world.Spell.Cast(self.MagicAttack, self.Potema, self.waveA01)
			world.Spell.Cast(self.MagicAttack, self.Potema, self.waveA02)
			self.step = S.PhaseOne
		end
		if self.step == S.PhaseOne then
			if not attack_pass(self, "ONE", 8.0) then next_phase(self, 0.75, S.RaiseTwo) end
			return
		end
		if self.step == S.RaiseTwo then
			raise_all(self, "waveA01", "waveA02")
			self.step = S.PhaseTwo
		end
		if self.step == S.PhaseTwo then
			if not attack_pass(self, "TWO", 6.0) then next_phase(self, 1.0, S.RaiseThree) end
			return
		end
		if self.step == S.RaiseThree then
			raise_all(self, "waveA01", "waveA02", "waveB01", "waveB02", "waveB03")
			self.step = S.PhaseThree
		end
		if self.step == S.PhaseThree then
			if attack_pass(self, "THREE", 4.0) then return end
			world.Form.RegisterForAnimationEvent(self, self.Potema, "EffectDoorHit")
			world.Spell.Cast(self.BeamAttack, self.Potema, self.TombDoor)
			if self.phase ~= "FOUR" then return finish(self) end
			world.ObjectReference.InterruptCast(self.Potema)
			world.ObjectReference.SetAnimationVariableFloat(self.Potema, "fPotemaFightVar", 0)
			world.ObjectReference.Enable(self.DefeatSFXmarker)
			world.ObjectReference.Disable(self.SFXidle01)
			world.ObjectReference.Disable(self.SFXidle02)
			self.step = S.Banishing
			self.t = self.t + 0.25
			return
		end
		if self.step == S.Banishing then
			world.Form.RegisterForAnimationEvent(self, self.Potema, "end")
			world.ObjectReference.PlayAnimation(self.Potema, "TransitionAnim")
			self.step = S.Transition
		end
	end

	local door_hit = C.__fn.onanimationevent
	function C:OnAnimationEvent(akSource, asEventName)
		door_hit(self, akSource, asEventName)
		if self.step ~= S.Transition or akSource ~= self.Potema or asEventName ~= "end" then return end
		world.Sound.Play(self.QSTMS06PotemaBanishExplosion, self.TombDoor)
		rt.call(self.TombDoor, "SetOpen", true)
		finish(self)
	end
end
