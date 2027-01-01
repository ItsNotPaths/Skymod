-- pex: nightmarehandler 6406ca4c
-- pex: oneffectstart b847eb68
-- The first hit bound the three controller scripts and waited 0.5 s before dispatching. The
-- mare's first nightmare started a 120 s window after which, unless every dream was fixed, the
-- dreams undid one per second. Now the first dispatch waits on a timer, and the window runs on
-- the mare controller (dunbluepalacenightmarescript.StartRevert), whose dreams it is about.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.settle_t = rt.timer_off()
	C.__vars.first_target = rt.form("Actor")
	local split_tick = C.__fn.ontick

	local function spawn(self, mare, i)
		local nightmare = rt.get(mare, "nightmare" .. i)
		world.ObjectReference.PlaceAtMe(rt.get(mare, "xSpawn" .. i), self.visualExplosion)
		world.ObjectReference.MoveTo(nightmare, rt.get(mare, "xSpawn" .. i))
		world.ObjectReference.Enable(nightmare)
		local ref = rt.cast(nightmare, "Actor")
		if ref then world.Actor.SetActorValue(ref, "health", 5000) end
	end

	-- nightmare i fixed: it becomes dream i
	local function fix(self, mare, i)
		local nightmare, dream = rt.get(mare, "nightmare" .. i), rt.get(mare, "dream" .. i)
		rt.set(mare, "dreamFixed", i)
		world.ObjectReference.PlaceAtMe(nightmare, self.visualExplosion)
		if i <= 3 then world.ObjectReference.MoveTo(dream, nightmare) end
		world.ObjectReference.Disable(nightmare)
		world.ObjectReference.Enable(dream)
	end

	local function dispatch(self, target)
		local arena, fear = self.bwpArenaScript, self.bwpFearScript
		if target == rt.get(arena, "playerThrallStorm") or target == rt.get(arena, "playerThrallFrost") or target == rt.get(arena, "playerThrallFire")
			or target == rt.get(arena, "bodyguardA") or target == rt.get(arena, "bodyguardB") then
			self:arenaTransformation(target)
		elseif self:amIANightmare(target) then
			self:nightMareHandler(target)
		elseif target == rt.get(fear, "pelagiusFear1") or target == rt.get(fear, "pelagiusFear2") or target == rt.get(fear, "pelagiusFear3")
			or target == rt.get(fear, "taunter1") or target == rt.get(fear, "taunter2") or target == rt.get(fear, "taunter3") then
			if world.Quest.GetCurrentStageID(self.pDA15Loathing) <= 40 then self:loathingTransformation(target) end
		end
	end

	function C:OnEffectStart(akTarget, akCaster)
		if not self.doOnce then return dispatch(self, akTarget) end
		self.bwpArenaScript = rt.cast(self.bwpArenaController, "dunBluePalaceArenaSCRIPT")
		self.bwpMareScript = rt.cast(self.bwpMareController, "dunBluePalaceNightmareSCRIPT")
		self.bwpFearScript = rt.cast(self.bwpFearController, "dunBluePalaceFearSCRIPT")
		self.doOnce = false
		self.first_target = akTarget
		self.settle_t = 0.5
	end

	function C:OnTick()
		split_tick(self)
		if self.settle_t == nil or self.settle_t > 0 then return end
		self.settle_t = nil
		dispatch(self, self.first_target)
	end

	function C:nightMareHandler(akTarget)
		local mare = self.bwpMareScript
		world.Actor.EvaluatePackage(rt.cast(rt.get(mare, "pelagiusMare"), "Actor"))
		if akTarget == rt.get(mare, "pelagiusMare") then
			local fixed = rt.get(mare, "dreamFixed")
			if fixed == 0 then
				spawn(self, mare, 1)
				rt.call(mare, "StartRevert", self.visualExplosion)
			elseif fixed >= 1 and fixed <= 4 then
				spawn(self, mare, fixed + 1)
			end
		end
		for i = 1, 5 do
			if akTarget == rt.get(mare, "nightmare" .. i) then
				fix(self, mare, i)
				if i == 5 then
					world.Quest.SetCurrentStageID(self.pDA15Terror, 40)
					local pelagius = rt.cast(rt.get(mare, "pelagiusMare"), "Actor")
					world.Actor.StopCombat(pelagius)
					world.Actor.SetGhost(pelagius, true)
					world.Actor.StopCombat(pelagius)
				end
				return
			end
		end
	end
end
