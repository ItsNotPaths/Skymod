-- pex: onequipped 88110660
-- OnEquipped ran a long chain of Utility.Wait between reads. Now a stage of rt.sequence per branch
-- (time travel vs. blind) plus a stopwatch; OnTick advances one step when its wait is due. The
-- event closes its own menu (script-api.md section 7).
local rt = require('skymod.rt')
local world = require('skymod.world')

local function trace(self, msg) world.Debug.Trace(tostring(self) .. " " .. msg) end

return function(C)
	C.__exits_menu = { OnEquipped = true } -- (hole exits-menu :tags (ui script) :sev gap) nothing reads __exits_menu: the read waits until the player closes the inventory
	-- each stage names the step that runs when `wait` runs out; Travel* is the MQ206 time-travel
	-- read, Blind* the normal read
	C.Read = rt.sequence("Idle",
		"TravelRead", "TravelReadSound", "TravelSound", "TravelWarp", "TravelMusic", "TravelFade",
		"TravelJump", "TravelIdleStop", "TravelFadeOut",
		"BlindIn", "BlindShake", "BlindIdleStop", "BlindOut")
	C.__vars.read = C.Read.Idle
	C.__vars.wait = rt.timer(0.0)
	C.__vars.reader = rt.form("Actor")

	local function add_music(self)
		if self.MUSSpecialElderScrollSquence then world.MusicType.Add(self.MUSSpecialElderScrollSquence) end
	end

	function C:OnEquipped(akActor)
		if akActor ~= world.Game.GetPlayer() then return end
		if self.read ~= C.Read.Idle then
			trace(self, "OnEquipped: already reading, dropped")
			return
		end
		self.reader = akActor
		local waitForUnequip = world.Actor.GetEquippedItemType(akActor, 0) > 0 or world.Actor.GetEquippedItemType(akActor, 1) > 0
		-- the stage is set before the first action, so an error below cannot let a second equip restart
		if rt.call(self.TimeWoundTrigger, "IsTriggerReady") and not world.Quest.IsStageDone(self.MQ206, 20) and world.Actor.GetSitState(akActor) == 0 then
			self.read, self.wait = C.Read.TravelRead, waitForUnequip and 2.0 or 0.0
			trace(self, "OnEquipped: time travel")
			world.Game.DisablePlayerControls(true, true, true, false, true, true, true, true, 0)
			world.Game.ForceFirstPerson()
			add_music(self)
		else
			local sitting = world.Actor.GetSitState(akActor) ~= 0
			self.read, self.wait = C.Read.BlindIn, sitting and 0.0 or 1.05
			trace(self, "OnEquipped: go blind")
			world.Game.DisablePlayerControls(false, false, false, false, false, true, false, false, 0)
			if not sitting then
				world.Game.ForceFirstPerson()
				world.Actor.EquipItem(akActor, self.ElderScrollHandAttachArmor, false, true)
				world.Actor.PlayIdle(akActor, self.idleReadElderScroll)
			end
		end
		self:OnTick()
	end

	function C:OnTick()
		if self.read == C.Read.Idle or self.wait > 0 then return end
		local S, step, a = C.Read, self.read, self.reader
		if step == S.TravelRead then
			self.read, self.wait = S.TravelReadSound, 0.5
			world.Actor.EquipItem(a, self.ElderScrollHandAttachArmor, false, true)
			world.Actor.PlayIdle(a, self.IdleReadElderScroll)
			world.Actor.DispelAllSpells(a)
		elseif step == S.TravelReadSound then
			self.read, self.wait = S.TravelSound, 0.75
			world.Sound.Play(self.QSTMQ206ElderScrollRead2DSound, a)
		elseif step == S.TravelSound then
			self.read, self.wait = S.TravelWarp, 0.75
			world.Sound.Play(self.QSTMQ206TimeTravel2DSound, a)
		elseif step == S.TravelWarp then
			self.read, self.wait = S.TravelMusic, 1.25
			world.VisualEffect.Play(self.FXTimeWarpCamAttachEffect, a, -1.0, nil)
		elseif step == S.TravelMusic then
			self.read, self.wait = S.TravelFade, 1.75
			add_music(self)
		elseif step == S.TravelFade then
			self.read, self.wait = S.TravelJump, 1.0
			world.ImageSpaceModifier.Apply(self.FadeToWhiteInOutImod, 1.0)
		elseif step == S.TravelJump then
			self.read, self.wait = S.TravelIdleStop, 4.0
			world.Quest.SetCurrentStageID(self.MQ206, 20)
			world.Weather.SetActive(self.SkyrimMQ206weather, true, false)
			world.VisualEffect.Play(self.FXTimeTravelCamAttachEffect, a, -1.0, nil)
			world.ImageSpaceModifier.ApplyCrossFade(self.FXTimeTravelImodStatic, 0.05)
		elseif step == S.TravelIdleStop then
			self.read, self.wait = S.TravelFadeOut, 5.0
			world.Actor.PlayIdle(a, self.IdleStop)
			world.ObjectReference.RemoveItem(a, self.ElderScrollHandAttachArmor, 1, true, nil)
		elseif step == S.TravelFadeOut then
			self.read = S.Idle
			world.ImageSpaceModifier.ApplyCrossFade(self.FXTimeTravelImodStatic02, 5.0)
		elseif step == S.BlindIn then
			self.read, self.wait = S.BlindShake, 0.5
			self.soundInstance01 = world.Sound.Play(self.OBJElderScrollBlindIn2D, a)
		elseif step == S.BlindShake then
			self.read, self.wait = S.BlindIdleStop, 3.0 -- wait(1) then wait(2)
			world.Game.ShakeCamera(nil, 0.5, 1.5)
			world.VisualEffect.Play(self.FXReadElderScrollEffect, a, 8.1, nil)
			world.ImageSpaceModifier.Apply(self.FXReadScrollsBlindImod, 1.0)
		elseif step == S.BlindIdleStop then
			self.read, self.wait = S.BlindOut, 1.9
			if world.Actor.GetSitState(a) == 0 then
				world.Actor.PlayIdle(a, self.IdleStop)
				world.ObjectReference.RemoveItem(a, self.ElderScrollHandAttachArmor, 1, true, nil)
			end
			world.Game.EnablePlayerControls(false, false, false, false, false, true, false, false, 0)
		elseif step == S.BlindOut then
			self.read = S.Idle
			self.soundInstance02 = world.Sound.Play(self.OBJElderScrollBlindOut2D, a)
		end
		trace(self, "OnEquipped step " .. tostring(step))
	end
end
