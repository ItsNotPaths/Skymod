-- pex: fadein 23d3238f
-- pex: fadeout 511de094
-- pex: firsttimetravel 713fe08e edd7b922
-- pex: setsail 9b8eeb92 e70abdf2
-- SetSail waited for Gjalund to stop talking, faded out (2.1 s), travelled and faded in (3 s).
-- The first trip to Solstheim instead rode the boat: fade in, 7 s, the ride idle's
-- BoatRideFadeOut event, fade out, 2 s of FinishBoatRide, then up to 3 s for the boat to load.
-- Now `sail` is the step, `sail_t` its clock, and the player's event ends the ride.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Sail = rt.sequence("Idle", "Talking", "FadingOut", "RideFadingIn", "Riding", "RideEnding",
		"RideFadingOut", "Disembarking", "BoatLoading", "FadingIn")
	local S = C.Sail
	C.__vars.sail = S.Idle
	C.__vars.sail_t = rt.timer(0.0)
	C.__vars.speaker = rt.form("Actor")
	C.__vars.cost = rt.int(1)
	C.__vars.TickRate = rt.float(0.1)
	local split_tick = C.__fn.ontick

	local function player() return world.Game.GetPlayer() end
	local function go(self, step, t)
		self.sail = step
		self.sail_t = t or 0.0
	end

	function C:FadeOut() world.ImageSpaceModifier.Apply(self.FadeToBlack) end
	function C:FadeIn() world.ImageSpaceModifier.PopTo(self.HoldBlack, self.FadeFromBlack) end

	function C:SetSail(akSpeaker, iCostFlag)
		if self.sail ~= S.Idle then return end
		self.speaker, self.cost = akSpeaker, iCostFlag or 1
		world.Game.DisablePlayerControls(true, true, true, true, true, true, true, true)
		world.Actor.StopCombatAlarm(player())
		go(self, S.Talking)
		self:OnTick()
	end

	function C:FirstTimeTravel()
		self.RidingTheBoat = true
		world.Game.ForceFirstPerson()
		rt.call(self.DLC2RRASGjalundAlias, "TryToMoveTo", self.GjalundOutOfSightMarker)
		for i = 1, rt.alen(self.DisableList) do world.ObjectReference.DisableNoWait(self.DisableList[i]) end
		world.ObjectReference.Enable(self.BoatNavmeshCutter)
		world.Game.FastTravel(self.BoatRideTarget)
		self:StowFollowers()
		world.Actor.PlayIdle(player(), self.BoatRideAnim)
		world.MusicType.Add(self.ArrivalMusic)
		self:FadeIn()
		go(self, S.RideFadingIn, 3.0)
	end

	local function pay(self)
		local price = (self.cost == 1 and self.DLC2CostToSail) or (self.cost == 2 and self.DLC2CostToSailx2)
		if price then world.ObjectReference.RemoveItem(player(), self.pGold001, rt.call(price, "GetValueInt")) end
	end

	local function arrive(self)
		world.Game.EnablePlayerControls()
		self:FadeIn()
		go(self, S.FadingIn, 3.0)
	end

	local function sail_tick(self)
		local s = self.sail
		if s == S.Idle or self.sail_t > 0 then return end
		if s == S.Talking then
			if world.ObjectReference.IsInDialogueWithPlayer(self.speaker) then return end
			self:FadeOut()
			go(self, S.FadingOut, 2.1)
		elseif s == S.FadingOut then
			world.ImageSpaceModifier.PopTo(self.FadeToBlack, self.HoldBlack)
			pay(self)
			if world.ObjectReference.GetWorldSpace(player()) == self.DLC2SolstheimWorld then
				world.Game.FastTravel(self.pDLC2RRWindhelmLandingMarker)
				arrive(self)
			elseif self.FirstTimeToSolstheim then
				self.FirstTimeToSolstheim = false
				self:FirstTimeTravel()
			else
				world.Game.FastTravel(self.pDLC2RRSolstheimLandingMarker)
				arrive(self)
			end
		elseif s == S.RideFadingIn then
			world.ImageSpaceModifier.Remove(self.FadeFromBlack)
			go(self, S.Riding, 7.0)
		elseif s == S.Riding then
			self.GjalundShouldTalk = true
			world.Form.RegisterForAnimationEvent(self, player(), "BoatRideFadeOut")
			go(self, S.RideEnding)
		elseif s == S.RideFadingOut then
			world.ImageSpaceModifier.PopTo(self.FadeToBlack, self.HoldBlack)
			world.Actor.PlayIdle(player(), self.IdleStop)
			self:FinishBoatRide()
			go(self, S.Disembarking, 2.0)
		elseif s == S.Disembarking then
			self.RidingTheBoat = false
			go(self, S.BoatLoading, 3.0)
		elseif s == S.FadingIn then
			world.ImageSpaceModifier.Remove(self.FadeFromBlack)
			go(self, S.Idle)
			world.Game.RequestAutoSave()
		end
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if self.sail ~= S.RideEnding or akSource ~= player() or asEventName ~= "BoatRideFadeOut" then return end
		self:FadeOut()
		go(self, S.RideFadingOut, 2.1)
	end

	function C:OnTick()
		split_tick(self)
		-- the boat wait ends when it loads or after 3 s, so it is checked before the clock guard
		if self.sail == S.BoatLoading and (world.ObjectReference.Is3DLoaded(self.RavenRockBoat) or self.sail_t <= 0) then arrive(self) end
		sail_tick(self)
	end
end
