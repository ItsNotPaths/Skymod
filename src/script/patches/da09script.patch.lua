-- pex: moveplayertoearth 894c1b8c
-- pex: moveplayertosky 669148b5
-- MovePlayerToEarth and MovePlayerToSky each chained fixed Utility.Wait calls around fades and
-- moves. Now two stage fields, each with its own stopwatch, read from the class's OnTick (which
-- already ticks for the S6-split TeleportPlayerToSky; that runs first, unchanged).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local split_tick = C.__fn.ontick
	C.__vars.TickRate = rt.float(0.05)

	C.Fall = rt.sequence("Idle", "Falling", "Bloom", "White")
	C.__vars.fall = C.Fall.Idle
	C.__vars.fallClock = rt.stopwatch(0.0)

	C.Sky = rt.sequence("Idle", "Fading", "Float1", "Float2")
	C.__vars.sky = C.Sky.Idle
	C.__vars.skyClock = rt.stopwatch(0.0)
	C.__vars.skyPlayer = rt.form("Actor")

	local FALL_TIME, PRE_EFFECT_TIME, FADE_TIME = 6.0, 1.0, 1.5
	local BLOOM_TIME = FALL_TIME - PRE_EFFECT_TIME - FADE_TIME

	function C:MovePlayerToEarth()
		if self.fall ~= C.Fall.Idle then return end -- a second start is dropped
		self:ForceCameraAndDisableControls()
		world.ObjectReference.Disable(self.DA09SkyPlaneCollision)
		self.fall = C.Fall.Falling
		self.fallClock = 0.0
	end

	function C:MovePlayerToSky()
		if self.sky ~= C.Sky.Idle then return end
		world.Game.EnableFastTravel(false)
		self:ForceCameraAndDisableControls()
		self:SafeGuardAgainstDragons(true)
		world.ObjectReference.PlayAnimation(self.DA09MeridiaStatueFXRef, "playanim01")
		world.ObjectReference.Enable(self.DA09SkyPlaneCollision)
		world.ObjectReference.MoveTo(self.DA09MeridiaRef, self.DA09MeridiaStartMarker)
		world.ObjectReference.Enable(self.DA09MeridiaRef)
		self.skyPlayer = world.Game.GetPlayer()
		world.ImageSpaceModifier.Apply(self.DA09SkyFadeInOut)
		self.sky = C.Sky.Fading
		self.skyClock = 0.0
	end

	function C:OnTick()
		split_tick(self)

		if self.fall == C.Fall.Falling and self.fallClock >= PRE_EFFECT_TIME then
			world.ImageSpaceModifier.ApplyCrossFade(self.DA09BloomIMOD, BLOOM_TIME)
			self.fall = C.Fall.Bloom
			self.fallClock = self.fallClock - PRE_EFFECT_TIME
		end
		if self.fall == C.Fall.Bloom and self.fallClock >= BLOOM_TIME then
			world.ImageSpaceModifier.ApplyCrossFade(self.DA09WhiteIMOD, FADE_TIME)
			self.fall = C.Fall.White
			self.fallClock = self.fallClock - BLOOM_TIME
		end
		if self.fall == C.Fall.White and self.fallClock >= FADE_TIME then
			local player = world.Game.GetPlayer()
			world.ObjectReference.MoveTo(player, self.DA09StatueMarker)
			world.ObjectReference.Disable(self.DA09SkyBeam2)
			world.ObjectReference.Disable(self.DA09MeridiaRef)
			world.ImageSpaceModifier.RemoveCrossFade(FALL_TIME)
			if world.Quest.GetCurrentStageID(self) > 300 then
				world.ObjectReference.Disable(self.DA09FXBeamSkyRef)
				world.ObjectReference.PlayAnimation(self.DA09MeridiaStatueFXRef, "playanim02")
				world.ObjectReference.Disable(self.QSTBeamMeridiaStatueLPRef)
			end
			world.Game.EnablePlayerControls()
			world.Game.EnableFastTravel(true)
			self:SafeGuardAgainstDragons(false)
			self.fall = C.Fall.Idle
		end

		if self.sky == C.Sky.Fading and self.skyClock >= 1.0 then
			rt.call(self.skyPlayer, "TranslateToRef", self.DA09FloatMarker1, 150, 0.0)
			self.sky = C.Sky.Float1
			self.skyClock = self.skyClock - 1.0
		end
		if self.sky == C.Sky.Float1 and self.skyClock >= 2.5 then
			rt.call(self.skyPlayer, "TranslateToRef", self.DA09SkyMarker, 4000, 0.0)
			self.sky = C.Sky.Float2
			self.skyClock = self.skyClock - 2.5
		end
		if self.sky == C.Sky.Float2 and self.skyClock >= 4.5 then
			world.ObjectReference.StopTranslation(self.skyPlayer)
			world.ObjectReference.Enable(self.DA09SkyBeam2)
			world.ObjectReference.Enable(self.QSTBeamMeridiaStatueLPRef)
			world.ObjectReference.MoveTo(self.skyPlayer, self.DA09SkyMarker)
			world.Game.EnableFastTravel(false)
			world.Game.EnablePlayerControls(true, false, false)
			self.sky = C.Sky.Idle
		end
	end
end
