-- pex: activatebox 733307f4
-- pex: activatesword 95eb5fca
-- pex: ready.onactivate b52f53e1
-- ActivateBox waited 0.5 s before its banish tail; Ready.OnActivate waited 2 s after either
-- ActivateBox or ActivateSword before returning to Ready, so it must now wait for ActivateBox's
-- own tail when it took that branch. ActivateSword itself has no direct wait: its four Summon()
-- calls are now non-blocking, which loses their ~1 s stagger but nothing after them reads
-- summoned/enabled state, so it needs no change.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.boxBusy = rt.bool(false)
	C.__vars.abPending = rt.bool(false)
	C.__vars.abT = rt.timer(0.0)
	C.__vars.rdyPending = rt.bool(false)
	C.__vars.rdyAwaitBox = rt.bool(false)
	C.__vars.rdyT = rt.timer(0.0)
	local Ready = rt.state(C, "Ready")

	function C:ActivateBox()
		self.boxBusy = true
		local player = world.Game.GetPlayer()
		if world.ObjectReference.GetItemCount(player, self.PaleBladeList) == 0 then
			world.Message.Show(self.NoSwordMessage)
			self.boxBusy = false
			return
		end
		if world.ObjectReference.GetItemCount(player, self.PaleBlade01) > 0 then world.ObjectReference.RemoveItem(player, self.PaleBlade01, 1, true); self.PaleBladeCount = 1
		elseif world.ObjectReference.GetItemCount(player, self.PaleBlade02) > 0 then world.ObjectReference.RemoveItem(player, self.PaleBlade02, 1, true); self.PaleBladeCount = 2
		elseif world.ObjectReference.GetItemCount(player, self.PaleBlade03) > 0 then world.ObjectReference.RemoveItem(player, self.PaleBlade03, 1, true); self.PaleBladeCount = 3
		elseif world.ObjectReference.GetItemCount(player, self.PaleBlade04) > 0 then world.ObjectReference.RemoveItem(player, self.PaleBlade04, 1, true); self.PaleBladeCount = 4
		elseif world.ObjectReference.GetItemCount(player, self.PaleBlade05) > 0 then world.ObjectReference.RemoveItem(player, self.PaleBlade05, 1, true); self.PaleBladeCount = 5
		end
		world.ObjectReference.Disable(self.InvisibleActivator)
		world.ObjectReference.Enable(self.SwordActivator)
		self.abPending = true
		self.abT = 0.5 -- fresh wait: ActivateBox is an external entry point
	end

	function C:OnTick()
		if self.abPending and self.abT <= 0 then
			self.abPending = false
			world.EffectShader.Play(self.SwordVFXShader, self.SwordActivator, -1.0)
			if not world.Actor.IsDead(rt.cast(self.PaleLady, "Actor")) then
				rt.call(self.InvisibleActivator, "RampRumble", 0.25, 1, 1600)
				world.Game.ShakeCamera()
				world.Sound.Play(self.rumbleSound, self)
				world.Quest.SetCurrentStageID(self.dunFrostmereCryptQST, self.FrostmereStageToSetOnBanish)
				world.Quest.SetCurrentStageID(self.dunFrostmereBanishToggleQST, self.ToggleStageToSetOnBanish)
				world.Actor.SetActorValue(rt.cast(self.PaleLady, "Actor"), "Variable06", 1)
				world.Actor.EvaluatePackage(rt.cast(self.PaleLady, "Actor"))
				rt.call(rt.cast(self.PaleLady, "dunfrostmerecryptfakesummon"), "Banish")
				rt.call(rt.cast(self.Wisp01, "dunfrostmerecryptfakesummon"), "Banish")
				rt.call(rt.cast(self.Wisp02, "dunfrostmerecryptfakesummon"), "Banish")
				rt.call(rt.cast(self.Wisp03, "dunfrostmerecryptfakesummon"), "Banish")
				world.ObjectReference.Disable(self.PaleLadyFurniture)
			end
			self.boxBusy = false
			if self.rdyAwaitBox then
				self.rdyAwaitBox = false
				self.rdyPending = true
				self.rdyT = 2.0 -- fresh wait: rdyT idles between Ready activations
			end
		end
		if self.rdyPending and self.rdyT <= 0 then
			self.rdyPending = false
			self:GotoState("Ready")
		end
	end

	function Ready:OnActivate(triggerRef)
		self:GotoState("Busy")
		if triggerRef == self.InvisibleActivator then
			self:ActivateBox()
			if self.boxBusy then
				self.rdyAwaitBox = true
				return
			end
		else
			self:ActivateSword(triggerRef)
		end
		self.rdyPending = true
		self.rdyT = 2.0 -- fresh wait: rdyT idles between Ready activations
	end
end
