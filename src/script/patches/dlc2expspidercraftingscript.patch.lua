-- pex: ready.onactivate 81b07fe2 1302dd3b
-- pex: scanforrecipes bac4b688 98342ff2
-- ScanForRecipes scanned a formlist (no wait), and on a match waited 0.33 s before giving the
-- item and swapping the recipe book; the match index is a fact (`scanI`) that survives the wait.
-- OnActivate (ready state) tries the Sigil lists first if installed (an extra 0.1 s gap after),
-- then the normal lists unless the Sigil scan already found something; `oaStage` carries which
-- scan is in flight. The class already ticks (S6 split, FillDynamicList's timer); call it first.
local rt = require('skymod.rt')
local world = require('skymod.world')

local OA = rt.sequence("Idle", "Sigil", "SigilGap", "Regular")

return function(C)
	C.__vars.scanBusy = rt.bool(false)
	C.__vars.scanFound = rt.bool(false)
	C.__vars.scanRecipes = rt.form("FormList")
	C.__vars.scanResults = rt.form("FormList")
	C.__vars.scanI = rt.int(0)
	C.__vars.scanT = rt.timer(0.0)
	C.__vars.oaStage = OA.Idle
	C.__vars.oaT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.05)

	function C:ScanForRecipes(Recipes, Results)
		if self.scanBusy then return end -- a run happens once
		local i, t, foundIdx = 0, world.FormList.GetSize(Recipes), nil
		while i < t do
			local currentRecipe = rt.cast(world.FormList.GetAt(Recipes, i), "formlist")
			if currentRecipe ~= nil and self:scanSubList(currentRecipe) then
				self:removeIngredients(currentRecipe)
				foundIdx = i
				break
			end
			i = i + 1
		end
		if foundIdx then
			self.scanRecipes, self.scanResults, self.scanI = Recipes, Results, foundIdx
			self.scanBusy, self.scanT = true, 0.33
		else
			self.scanFound = false
		end
	end

	local Ready = rt.state(C, "ready")
	function Ready:OnActivate(actronaut)
		self:GotoState("busy")
		if self.sigilstoneinstalled then
			self:ScanForRecipes(self.sigilrecipelist, self.sigilresultlist)
			self.oaStage = OA.Sigil
		else
			self:ScanForRecipes(self.recipelist, self.resultlist)
			self.oaStage = OA.Regular
		end
	end

	local function finish_scan(self)
		self.scanBusy = false
		local i, Results = self.scanI, self.scanResults
		local player = world.Game.GetPlayer()
		local resultList = rt.cast(world.FormList.GetAt(Results, i), "formlist")
		if resultList ~= nil then
			world.ObjectReference.AddItem(player, world.FormList.GetAt(resultList, 0), world.FormList.GetSize(resultList))
		else
			world.ObjectReference.AddItem(player, world.FormList.GetAt(Results, i))
		end
		local book = world.FormList.GetAt(self.recipebookliststatic, i)
		local box = world.ObjectReference.GetLinkedRef(self)
		if box and world.ObjectReference.GetItemCount(box, book) > 0 then
			world.ObjectReference.RemoveItem(box, book)
			world.ObjectReference.AddItem(player, book)
		end
		if self.lastsummonedobject then
			local last = rt.cast(self.lastsummonedobject, "actor")
			if last and world.Actor.IsDead(last) then
				world.ObjectReference.RemoveAllItems(self.lastsummonedobject, self.dropbox, false, true)
				world.ObjectReference.Disable(self.lastsummonedobject)
				world.ObjectReference.Delete(self.lastsummonedobject)
			end
		end
		self.scanFound = true
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)

		if self.scanBusy and self.scanT <= 0 then finish_scan(self) end

		if self.oaStage == OA.Sigil then
			if self.scanBusy then return end
			self.oaStage, self.oaT = OA.SigilGap, 0.1
		elseif self.oaStage == OA.SigilGap then
			if self.oaT > 0 then return end
			if not self.sigilstoneinstalled or not self.scanFound then
				self:ScanForRecipes(self.recipelist, self.resultlist)
				self.oaStage = OA.Regular
			else
				self.oaStage = OA.Idle
				self:GotoState("ready")
			end
		elseif self.oaStage == OA.Regular then
			if self.scanBusy then return end
			self.oaStage = OA.Idle
			self:GotoState("ready")
		end
	end
end
