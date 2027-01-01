-- pex: waiting.onactivate 48142e52 18add802
-- pex: workonpillar 8c71d84a 2ac3f64d
-- WorkOnPillar ran a fixed sequence of four fades (2 s each) then polled IsFurnitureInUse every
-- 1 s. Now a stage plus a timer walk the same sequence in OnTick. Waiting.OnActivate no longer
-- waits itself, but when it starts WorkOnPillar it must stay Busy until WorkOnPillar's own tail
-- returns to Waiting; the ready-spell and not-ready-message branches are unchanged (no wait).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.WOP = rt.sequence("Idle", "Fade", "Settle", "Hold", "Furniture")
	C.__vars.wopStage = C.WOP.Idle
	C.__vars.wopBusy = rt.bool(false)
	C.__vars.wopSleepMove = rt.bool(true)
	C.__vars.wopT = rt.timer(0.0)
	local Waiting = rt.state(C, "Waiting")

	function C:WorkOnPillar(bSleepMove)
		if bSleepMove == nil then bSleepMove = true end
		if self.wopBusy then return end -- a second start while one runs is dropped
		if not world.ObjectReference.GetLinkedRef(self) then return end
		self.wopBusy = true
		self.wopSleepMove = bSleepMove
		world.Game.DisablePlayerControls()
		if bSleepMove == false then
			world.ImageSpaceModifier.Apply(self.FadeToBlackImod)
			world.Sound.Play(self.MAGStandingStoneActivateA, world.Game.GetPlayer())
		else
			world.ImageSpaceModifier.PopTo(self.FadeToBlackImod, self.FadeToBlackHoldImod)
		end
		self.wopStage = C.WOP.Fade
		self.wopT = 2.0 -- fresh wait: WorkOnPillar is an external entry point
	end

	function C:OnTick()
		if self.wopStage == C.WOP.Idle then return end
		if self.wopStage == C.WOP.Fade then
			if self.wopT > 0 then return end
			if self.wopSleepMove == false then world.ImageSpaceModifier.PopTo(self.FadeToBlackImod, self.FadeToBlackHoldImod) end
			world.Game.ForceThirdPerson()
			world.ObjectReference.MoveTo(world.Game.GetPlayer(), world.ObjectReference.GetLinkedRef(self))
			world.Scene.Start(self.DLC2PillarMiraakVoice)
			self.wopStage = C.WOP.Settle
			self.wopT = self.wopT + 2.0
			return
		end
		if self.wopStage == C.WOP.Settle then
			if self.wopT > 0 then return end
			world.ImageSpaceModifier.PopTo(self.FadeToBlackHoldImod, self.FadeToBlackBackImod)
			world.ImageSpaceModifier.Remove(self.FadeToBlackHoldImod)
			world.Sound.Play(self.MAGStandingStoneActivateB, world.Game.GetPlayer())
			self.wopStage = C.WOP.Hold
			self.wopT = self.wopT + 2.0
			return
		end
		if self.wopStage == C.WOP.Hold then
			if self.wopT > 0 then return end
			world.Game.EnablePlayerControls()
			self.wopStage = C.WOP.Furniture
		end
		if self.wopStage == C.WOP.Furniture then
			if self.wopT > 0 then return end
			local furniture = world.ObjectReference.GetLinkedRef(self)
			if furniture and world.ObjectReference.IsFurnitureInUse(furniture) then
				self.wopT = self.wopT + 1.0
				return
			end
			world.Scene.Stop(self.DLC2PillarMiraakVoice)
			world.Quest.SetCurrentStageID(self.DLC2Pillar, 100)
			self.wopStage = C.WOP.Idle
			self.wopBusy = false
			self:GotoState("Waiting") -- the sole terminal state; harmless if already there
		end
	end

	function Waiting:OnActivate(akActionRef)
		self:GotoState("Busy")
		local player = world.Game.GetPlayer()
		if akActionRef == player then
			if self.Freed then
				if world.GlobalVariable.GetValue(self.GameDaysPassed) > self.DelayReady and not world.Actor.HasSpell(player, self.DLC2SpellLearned) then
					self.DelayReady = world.GlobalVariable.GetValue(self.GameDaysPassed) + 0.75
					world.ObjectReference.PlayAnimation(self, "stage3")
					world.Sound.Play(self.DLC2StoneActivateSound, self)
					local ref = rt.cast(akActionRef, "Actor")
					if ref then world.Actor.AddSpell(ref, self.DLC2SpellLearned, true) end
					world.Spell.Cast(self.DLC2SacredStoneSpell, akActionRef)
				else
					world.Message.Show(self.DLC2StandingStoneNotReadyMsg)
				end
				self:GotoState("Waiting")
			else
				self:WorkOnPillar(false) -- its own tail returns to Waiting once done
			end
		else
			if not self.Freed and rt.cast(akActionRef, "Actor") then
				self:WorkOnPillarNPC(rt.cast(akActionRef, "Actor"))
			end
			self:GotoState("Waiting")
		end
	end
end
