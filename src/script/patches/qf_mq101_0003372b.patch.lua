-- pex: fragment_175 08772782
-- pex: fragment_27 1941028e
-- pex: fragment_156 e9ac7a8e
-- Fragment_175 (Helgen carts, stage 12): polled 0.2s while nine actors were not yet 3D loaded
-- (the original list skips Alias_StormcloakPrisoner01, kept as is), then tethered both carts,
-- waited 1s, and put everyone in place. A stage plus one timer now does the same in OnTick. The
-- class already ticks for other fragments' splits; call it first.
-- Fragment_27 and Fragment_156 (race menu, stages 10 and 5): each waited 1s, opened the race
-- menu, waited 1s more, then asked which side to take (already split by S6 into their own
-- `fragment_27.*`/`fragment_156.*` vars and OnTick, but the ask happens mid-split and can't be
-- reached there). Ours runs the two 1s waits itself, asks, and never touches the split's own vars
-- so its dormant continuation never fires.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Cart = rt.sequence("Idle", "AwaitLoad", "Tethered")
	C.__vars.cart = C.Cart.Idle
	C.__vars.cartT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.2)
	local S = C.Cart

	-- who rides which cart; the original did not wait for the optional one to load
	local RIDERS = {
		{ alias = "ImperialSoldier01", cart = 2, idle = "IdleCartDriverSway" },
		{ alias = "Ralof", cart = 2, idle = "IdleCartPrisonerDSway" },
		{ alias = "Prisoner01", cart = 2, idle = "IdleCartPrisonerBSway" },
		{ alias = "Ulfric", cart = 2, idle = "IdleCartPrisonerASway" },
		{ alias = "ImperialSoldier02", cart = 1, idle = "IdleCartDriverSway" },
		{ alias = "StormcloakPrisoner01", cart = 1, idle = "IdleCartPrisonerCSway", optional = true },
		{ alias = "StormcloakPrisoner02", cart = 1, idle = "IdleCartPrisonerBSway" },
		{ alias = "StormcloakPrisoner03", cart = 1, idle = "IdleCartPrisonerDSway" },
		{ alias = "StormcloakPrisoner04", cart = 1, idle = "IdleCartPrisonerASway" },
	}

	local function all_loaded(self)
		for _, rider in ipairs(RIDERS) do
			local actor = world.ReferenceAlias.GetReference(self["Alias_" .. rider.alias])
			if not rider.optional and not (actor and world.ObjectReference.Is3DLoaded(actor)) then return false end
		end
		return world.ObjectReference.Is3DLoaded(world.Game.GetPlayer())
	end

	local function board(self)
		local player = world.Game.GetPlayer()
		local carts = { [1] = world.ReferenceAlias.GetReference(self.Alias_Cart1), [2] = world.ReferenceAlias.GetReference(self.Alias_Cart2) }
		for _, rider in ipairs(RIDERS) do
			local actor = world.ReferenceAlias.GetReference(self["Alias_" .. rider.alias])
			if actor then
				world.Actor.SetVehicle(actor, carts[rider.cart])
				world.Actor.PlayIdle(actor, self[rider.idle])
			end
		end
		world.Actor.SetVehicle(player, carts[2])
		world.Actor.PlayIdle(player, self.IdleCartPrisonerCIdle)
		local ulfric = world.ReferenceAlias.GetReference(self.Alias_Ulfric)
		if ulfric then world.Actor.EquipItem(ulfric, self.ArmorGag, false, false) end
	end

	function C:Fragment_175()
		if self.cart ~= S.Idle then return end -- a run happens once
		world.Game.SetHudCartMode()
		self.cart = S.AwaitLoad
	end

	C.Race = rt.sequence("Idle", "PreMenu", "PostMenu")
	local R = C.Race
	C.__vars.race27 = R.Idle
	C.__vars.race27T = rt.timer(0.0)
	C.__vars.asking27 = rt.bool(false)
	C.__vars.race156 = R.Idle
	C.__vars.race156T = rt.timer(0.0)
	C.__vars.asking156 = rt.bool(false)

	function C:Fragment_27()
		if self.race27 ~= R.Idle or self.asking27 then return end -- a call while it waits is dropped
		world.Game.SetInChargen(false, false, false)
		world.ObjectReference.MoveTo(world.Game.GetPlayer(), self.HelgenEndMarker, 0.0, 0.0, 0.0, true)
		world.Game.FadeOutGame(false, true, 1.0, 1.0)
		self.race27 = R.PreMenu
		self.race27T = 1.0
	end

	local function answerRace27(self)
		if self.race27 == R.PreMenu and self.race27T <= 0 then
			world.Game.ShowRaceMenu()
			self.race27 = R.PostMenu
			self.race27T = 1.0
		elseif self.race27 == R.PostMenu and self.race27T <= 0 then
			self.race27 = R.Idle
			rt.call(rt.cast(self, "MQ101QuestScript"), "AddRaceSpells")
			self.asking27 = true
			world.Message.Show(self.TempChooseSidesMessage)
		elseif self.asking27 then
			local choice = world.Message.Answer(self.TempChooseSidesMessage)
			if choice < 0 then return world.Message.Show(self.TempChooseSidesMessage) end
			self.asking27 = false
			if choice == 0 then
				rt.call(self.Alias_Hadvar, "TryToMoveTo", self.HelgenFriendMarker)
				world.Quest.SetCurrentStageID(self.MQ102A, 1)
			else
				rt.call(self.Alias_Ralof, "TryToMoveTo", self.HelgenFriendMarker)
				world.Quest.SetCurrentStageID(self.MQ102B, 1)
			end
			world.Quest.SetCurrentStageID(self, 25)
			world.Quest.SetCurrentStageID(self, 26)
			world.Quest.SetCurrentStageID(self, 1000)
			world.MusicType.Remove(self.MUSDungeonChargen)
			world.MusicType.Remove(self.MUSCombatBossChargen)
			world.ObjectReference.Disable(self.ExtHelgenAttackASREF, false)
			world.Quest.Stop(self)
		end
	end

	function C:Fragment_156()
		if self.race156 ~= R.Idle or self.asking156 then return end -- a call while it waits is dropped
		world.Game.SetInChargen(false, false, false)
		world.Game.DisablePlayerControls(true, true, false, false, false, true, true, false, 0)
		local player = world.Game.GetPlayer()
		world.ObjectReference.RemoveAllItems(player, nil, false, false)
		world.Actor.EquipItem(player, self.ClothesPrisoner, false, false)
		world.Actor.EquipItem(player, self.ClothesPrisonerShoes, false, false)
		world.ObjectReference.MoveTo(player, self.HelgenEndMarker, 0.0, 0.0, 0.0, true)
		self.race156 = R.PreMenu
		self.race156T = 1.0
	end

	local function answerRace156(self)
		if self.race156 == R.PreMenu and self.race156T <= 0 then
			world.Game.ShowRaceMenu()
			self.race156 = R.PostMenu
			self.race156T = 1.0
		elseif self.race156 == R.PostMenu and self.race156T <= 0 then
			self.race156 = R.Idle
			self.asking156 = true
			world.Message.Show(self.TempChooseSidesMessage2)
		elseif self.asking156 then
			local choice = world.Message.Answer(self.TempChooseSidesMessage2)
			if choice < 0 then return world.Message.Show(self.TempChooseSidesMessage2) end
			self.asking156 = false
			world.Quest.SetCurrentStageID(self, choice == 0 and 6 or 7)
			world.Game.EnablePlayerControls(true, false, false, true, true, false, false, true, 0)
		end
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		answerRace27(self)
		answerRace156(self)
		if self.cart == S.Idle then return end
		if self.cart == S.AwaitLoad then
			if not all_loaded(self) then return end
			local ref = world.ReferenceAlias.GetReference(self.Alias_Cart1)
			if ref then world.ObjectReference.TetherToHorse(ref, world.ReferenceAlias.GetReference(self.Alias_CartHorse1)) end
			ref = world.ReferenceAlias.GetReference(self.Alias_Cart2)
			if ref then world.ObjectReference.TetherToHorse(ref, world.ReferenceAlias.GetReference(self.Alias_CartHorse2)) end
			self.cart = S.Tethered
			self.cartT = 1.0
			return
		end
		if self.cartT > 0 then return end
		self.cart = S.Idle
		board(self)
	end
end
