-- pex: onactivate df9a3d21
-- pex: updatefish b5bd4e08
-- pex: updatesinglefish e7ef2632
-- OnActivate opened the loot menu, waited 0.25 s, then called UpdateFish. Opening the loot menu
-- here is not one of the three menu-pausing natives (script-api.md section 7), so the 0.25 s is a
-- plain timer, not menu-gated. UpdateFish placed three fish in turn, each waiting for its own 3D
-- load then a random settle delay; the three slots do not depend on each other, so they now run
-- side by side, gated by the class's own "UpdatingFish" busy state.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.activateT = rt.timer_off()
	C.__vars.slot1t = rt.timer_off()
	C.__vars.slot2t = rt.timer_off()
	C.__vars.slot3t = rt.timer_off()
	C.__vars.slot1settled = rt.bool(false)
	C.__vars.slot2settled = rt.bool(false)
	C.__vars.slot3settled = rt.bool(false)
	C.__vars.adhocT = rt.timer_off() -- a direct UpdateSingleFish call: not one of the three named slots
	C.__vars.adhocSettled = rt.bool(false)
	C.__vars.adhocRef = rt.form("ObjectReference")

	local function start_slot(self, n)
		local s = string.format("%02d", n)
		local ref = self["placedfishref" .. s]
		if ref then
			rt.call(ref, "StopPathing")
			world.ObjectReference.Disable(ref)
			world.ObjectReference.Delete(ref)
			self["placedfishref" .. s] = nil
		end
		self["slot" .. n .. "settled"] = false
		self["slot" .. n .. "t"] = nil
		local target = self["placedfishform" .. s]
		if not target then return end
		local marker = world.ObjectReference.GetLinkedRef(self, self["ccbgssse001_fishtankmarkerkw" .. s])
		local placed = marker and world.ObjectReference.PlaceAtMe(marker, target)
		self["placedfishref" .. s] = placed
		if placed then rt.call(placed, "StartPathing", marker) end
	end

	local function slot_busy(self, n)
		local s = string.format("%02d", n)
		return self["placedfishref" .. s] and not self["slot" .. n .. "settled"]
	end

	-- Papyrus's UpdateSingleFish is a public function of its own, not just UpdateFish's helper.
	-- A direct call (a mod) places and settles its fish the same non-blocking way.
	function C:UpdateSingleFish(targetFish, placedFishRef, targetMarker)
		if placedFishRef then
			rt.call(placedFishRef, "StopPathing")
			world.ObjectReference.Disable(placedFishRef)
			world.ObjectReference.Delete(placedFishRef)
		end
		if not targetFish then return nil end
		local placed = world.ObjectReference.PlaceAtMe(targetMarker, targetFish)
		if placed then rt.call(placed, "StartPathing", targetMarker) end
		self.adhocRef, self.adhocSettled, self.adhocT = placed, false, nil
		if self:GetState() ~= "UpdatingFish" then self:GotoState("UpdatingFish") end
		return placed
	end

	function C:UpdateFish()
		if self:GetState() == "UpdatingFish" then return end -- a second start is dropped
		if not world.ObjectReference.Is3DLoaded(self) then
			self.queuedupdate = true
			return
		end
		self:GotoState("UpdatingFish")
		for n = 1, 3 do start_slot(self, n) end
	end

	function C:OnActivate(akActionRef)
		world.Message.Show(self.ccbgssse001_fishtankroomleftmsg, self.maxfishallowed - self.currentfishcount)
		if rt.call(self.fishtankactivated, "GetValueInt") == 0 then
			world.Message.Show(self.fishtankfirsttimemsg)
			world.GlobalVariable.SetValue(self.fishtankactivated, 1)
		end
		world.ObjectReference.Activate(self, world.Game.GetPlayer(), true)
		self.activateT = 0.25
	end

	function C:OnTick()
		if self.activateT then
			if self.activateT > 0 then return end
			self.activateT = nil
			self:UpdateFish()
			return
		end
		if self:GetState() ~= "UpdatingFish" then return end
		for n = 1, 3 do
			local s = string.format("%02d", n)
			local ref = self["placedfishref" .. s]
			if ref and not self["slot" .. n .. "settled"] then
				local t = self["slot" .. n .. "t"]
				if t == nil then
					if world.ObjectReference.Is3DLoaded(ref) then
						world.ObjectReference.SetScale(ref, 0.75) -- on load, before the settle wait, as in Papyrus
						self["slot" .. n .. "t"] = world.Utility.RandomFloat(0.0, 0.3)
					end
				elseif t <= 0 then
					self["slot" .. n .. "settled"] = true
				end
			end
		end
		if self.adhocRef and not self.adhocSettled then
			local t = self.adhocT
			if t == nil then
				if world.ObjectReference.Is3DLoaded(self.adhocRef) then
					world.ObjectReference.SetScale(self.adhocRef, 0.75)
					self.adhocT = world.Utility.RandomFloat(0.0, 0.3)
				end
			elseif t <= 0 then
				self.adhocSettled = true
			end
		end
		if not (slot_busy(self, 1) or slot_busy(self, 2) or slot_busy(self, 3))
			and not (self.adhocRef and not self.adhocSettled) then
			self:GotoState("")
		end
	end
end
