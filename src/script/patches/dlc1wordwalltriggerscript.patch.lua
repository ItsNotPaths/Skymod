-- pex: onupdate 1569b5d8
-- pex: startfx b268f1f4
-- OnUpdate looped every tick (wait(0)) while iInTrigger>0 and the word was unlearned, starting or
-- stopping the FX. StartFX's one wait (player close enough) fired once, then held state "done"
-- until it finished. `fxOn` replaces the local cleanUpFinished; a stage field carries StartFX's wait.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Learn = rt.sequence("Idle", "Waiting")

return function(C)
	C.__vars.fxOn = rt.bool(false)
	C.__vars.learn = Learn.Idle
	C.__vars.learnT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.05) -- wait(0): every tick the poll ran

	function C:OnUpdate()
		if self:GetState() == "updating" then return end -- the state's own onupdate is a no-op already
		self:GotoState("updating")
		self.fxOn = false
	end

	function C:StartFX()
		local player = world.Game.GetPlayer()
		local dist = world.ObjectReference.GetDistance(player, self.looktarget)
		if (dist < self.innerradius and not world.Actor.IsInCombat(player)) or dist <= 200 then
			self:GotoState("done")
			self.wordlearned = true
			world.ImageSpaceModifier.Apply(self.wordimodwordlearned, 1)
			self.learn, self.learnT = Learn.Waiting, 2.0
			return
		end
		if dist < self.middleradius and dist >= self.innerradius then
			if not self.finishedimod03 and not world.Actor.IsInCombat(player) then
				world.ImageSpaceModifier.ApplyCrossFade(self.imodloop03, 0.25)
				self.finishedimod02, self.finishedimod03 = false, true
			end
			if not self.finishedwordanim03 then
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark3Wild") end
				self.finishedwordanim02, self.finishedwordanim03 = true, true
			end
			return
		end
		if dist < self.outerradius and dist >= self.middleradius then
			if self.finishedimod03 then
				self.finishedwordanim03 = false
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark3ExitWild") end
				self.finishedwordanim02 = true
			end
			if not self.finishedimod02 and not world.Actor.IsInCombat(player) then
				world.ImageSpaceModifier.ApplyCrossFade(self.imodloop02, 0.25)
				self.finishedimod03, self.finishedimod02 = false, true
			end
			if not self.finishedwordanim02 then
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark2Wild") end
				self.finishedwordanim02, self.finishedwordanim03 = true, false
			end
			return
		end
		if dist < 2000 and dist >= self.outerradius then
			if self.finishedimod02 or self.finishedimod03 then
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark2ExitWild") end
				world.ImageSpaceModifier.RemoveCrossFade(0.5)
				self.finishedimod02, self.finishedimod03 = false, false
				self.finishedwordanim02, self.finishedwordanim03 = false, false
			end
		end
	end

	function C:OnTick()
		local updating = self:GetState() == "updating"
		if updating and self.iintrigger > 0 and not self.wordlearned then
			if self:isLooking() then
				self:StartFX()
				self.fxOn, self.doonce = true, false
			elseif self.fxOn then
				self:StopFX()
				self.fxOn = false
			elseif not self.doonce then
				self.doonce = true
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "DarkXWild") end
			end
		else
			-- the loop's tail: learning the word moved StartFX to "done", and the fx still clears
			if self.fxOn then
				self:StopFX()
				self.fxOn = false
			end
			if updating then self:GotoState("") end
		end
		if self.learn == Learn.Waiting and self.learnT <= 0 then
			if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Learned") end
			self.finishedimod02, self.finishedimod03 = false, false
			world.Game.TeachWord(self.myword)
			if self.shoutglobal then world.GlobalVariable.SetValue(self.shoutglobal, world.GlobalVariable.GetValue(self.shoutglobal) + 1) end
			if self.wordsound then world.ObjectReference.DisableNoWait(self.wordsound) end
			if self.soundwallwhisper then world.ObjectReference.DisableNoWait(self.soundwallwhisper) end
			if self.myquest then world.Quest.SetCurrentStageID(self.myquest, self.mystage) end
			if self.myenabler then world.ObjectReference.EnableNoWait(self.myenabler) end
			if self.mylocrefmarker then world.ObjectReference.DisableNoWait(self.mylocrefmarker) end
			self:PokeWordWallListenerQuests()
			self.learn = Learn.Idle
		end
	end
end
