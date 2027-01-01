-- pex: onupdate cb879ed4
-- pex: startfx 06fbb59c
-- The Sanctuary word wall overrides WordWallTriggerScript the same way: OnUpdate's busy loop and
-- StartFX's 2s finish wait both become OnTick. Differs from the base script: no distance<=200
-- shortcut, IMODLoop02/03 are removed (not just reset) on finish, no listener quests are poked,
-- and the idle-look animation only plays while the player is in combat.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.wwticking = rt.bool(false)
	C.__vars.wwclean = rt.bool(true)
	C.__vars.learnt = rt.timer_off()

	local function finish_learned(self)
		if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Learned") end
		world.ImageSpaceModifier.Remove(self.imodloop02)
		world.ImageSpaceModifier.Remove(self.imodloop03)
		self.finishedimod02 = false
		self.finishedimod03 = false
		world.Game.TeachWord(self.myword)
		world.GlobalVariable.SetValue(self.shoutglobal, world.GlobalVariable.GetValue(self.shoutglobal) + 1)
		if self.wordsound then world.ObjectReference.DisableNoWait(self.wordsound, false) end
		world.ObjectReference.DisableNoWait(self.soundwallwhisper, false)
		if self.myquest then world.Quest.SetCurrentStageID(self.myquest, self.mystage) end
		if self.myenabler then world.ObjectReference.EnableNoWait(self.myenabler, false) end
	end

	function C:StartFX()
		local player = world.Game.GetPlayer()
		local dist = world.ObjectReference.GetDistance(player, self.looktarget)
		if dist < self.innerradius then
			self:GotoState("done")
			self.wordlearned = true
			world.ImageSpaceModifier.Apply(self.wordimodwordlearned, 1)
			self.learnt = 2.0
			return
		end
		if dist < self.middleradius and dist >= self.innerradius then
			if self.wordsound then world.ObjectReference.EnableNoWait(self.wordsound, false) end
			world.ObjectReference.EnableNoWait(self.soundwallwhisper, false)
			if not self.finishedimod03 and not world.Actor.IsInCombat(player) then
				world.ImageSpaceModifier.ApplyCrossFade(self.imodloop03, 0.25)
				self.finishedimod02 = false
				self.finishedimod03 = true
			end
			if not self.finishedwordanim03 then
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark3Wild") end
				self.finishedwordanim02 = true
				self.finishedwordanim03 = true
			end
			return
		end
		if dist < self.outerradius and dist >= self.middleradius then
			if self.wordsound then world.ObjectReference.DisableNoWait(self.wordsound, false) end
			world.ObjectReference.DisableNoWait(self.soundwallwhisper, false)
			if self.finishedimod03 then
				self.finishedwordanim03 = false
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark3ExitWild") end
				self.finishedwordanim02 = true
			end
			if not self.finishedimod02 and not world.Actor.IsInCombat(player) then
				world.ImageSpaceModifier.ApplyCrossFade(self.imodloop02, 0.25)
				self.finishedimod03 = false
				self.finishedimod02 = true
			end
			if not self.finishedwordanim02 then
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark2Wild") end
				self.finishedwordanim02 = true
				self.finishedwordanim03 = false
			end
			return
		end
		if dist < 2000 and dist >= self.outerradius then
			if self.finishedimod02 or self.finishedimod03 then
				if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "Dark2ExitWild") end
				world.ImageSpaceModifier.RemoveCrossFade(0.5)
				self.finishedimod02 = false
				self.finishedimod03 = false
				self.finishedwordanim02 = false
				self.finishedwordanim03 = false
			end
		end
	end

	function C:OnUpdate()
		if self.wwticking then return end -- RegisterForUpdate is one-shot; a second start is dropped
		self.wwticking = true
		self.wwclean = true
		self:OnTick() -- Papyrus checked at once (wait(0))
	end

	function C:OnTick()
		if self.learnt ~= nil then
			if self.learnt > 0 then return end
			self.learnt = nil
			finish_learned(self)
			return
		end
		if not self.wwticking then return end
		if self.iintrigger <= 0 or self.wordlearned then
			if not self.wwclean then
				self:StopFX()
				self.wwclean = true
			end
			self.wwticking = false
			return
		end
		local player = world.Game.GetPlayer()
		if self:isLooking() then
			self:StartFX()
			self.wwclean = false
			self.doonce = false
		elseif not self.wwclean then
			self:StopFX()
			self.wwclean = true
		elseif not self.doonce and world.Actor.IsInCombat(player) then
			self.doonce = true
			if self.wordwall then world.ObjectReference.PlayAnimation(self.wordwall, "DarkXWild") end
		end
	end
end
