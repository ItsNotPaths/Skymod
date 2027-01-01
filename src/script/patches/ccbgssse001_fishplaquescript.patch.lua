-- pex: displayfish 29f369fc
-- pex: positionfishanddisablephysics a729717c
-- PositionFishAndDisablePhysics polled Is3DLoaded on the dropped fish, then set its motion type and
-- moved it to a size-matched marker. DisplayFish ran that inline, then cleared BlockActivation once
-- it returned. Now the fish ref is a fact (pendingFish); OnTick finishes the positioning and the
-- BlockActivation(false)/ForceRefTo tail that used to follow the call in DisplayFish.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.pendingFish = rt.form("ObjectReference")

	function C:DisplayFish(akFish)
		local theFish = world.ObjectReference.DropObject(self.plaquecontainer, akFish, 1)
		if not theFish then return end
		local ref = world.ObjectReference.GetLinkedRef(self, self.ccbgssse001_fishplaqueactivatorkw)
		if ref then world.ObjectReference.MoveTo(ref, self, 0.0, 0.0, 0.0, false) end
		self:PositionFishAndDisablePhysics(theFish)
	end

	function C:PositionFishAndDisablePhysics(akFishOnDisplayRef)
		if not akFishOnDisplayRef then return end
		if self.pendingFish then return end -- a second start while one is under way is dropped
		world.ObjectReference.MoveTo(akFishOnDisplayRef, self.playerref)
		world.ObjectReference.BlockActivation(akFishOnDisplayRef, true)
		self.pendingFish = akFishOnDisplayRef
	end

	function C:OnTick()
		local f = self.pendingFish
		if not f then return end
		if not world.ObjectReference.Is3DLoaded(f) then return end
		self.pendingFish = nil

		world.ObjectReference.SetMotionType(f, rt.get(self, "Motion_Keyframed"), false)
		local akFishForm = world.ObjectReference.GetBaseObject(f)
		local displayMarker
		if world.FormList.HasForm(self.ccbgssse001_fishplaquesmallfishlist, akFishForm) then
			displayMarker = world.ObjectReference.GetLinkedRef(self, self.ccbgssse001_fishplaquesmallfishmarkerkw)
		elseif world.FormList.HasForm(self.ccbgssse001_fishplaquelargefishlist, akFishForm) then
			displayMarker = world.ObjectReference.GetLinkedRef(self, self.ccbgssse001_fishplaquelargefishmarkerkw)
		elseif world.FormList.HasForm(self.ccbgssse001_fishplaquexlargefishlist, akFishForm) then
			displayMarker = world.ObjectReference.GetLinkedRef(self, self.ccbgssse001_fishplaquexlargefishmarkerkw)
		end
		world.ObjectReference.MoveTo(f, displayMarker)

		-- DisplayFish's own tail, moved here since it must follow positioning, not the start of it.
		world.ReferenceAlias.ForceRefTo(self.plaquefishalias, f)
		world.ObjectReference.BlockActivation(f, false)
	end
end
