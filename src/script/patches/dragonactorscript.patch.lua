-- pex: deadandwaiting.onbeginstate f038cb11 d4e6ad07
-- MQKillDragonScript.DeathSequence runs here, one run per dying dragon: a stage and a stopwatch.
-- The quest holds the art and the rewards. deadAndWaiting polled the player distance each second.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Death = rt.sequence("Idle", "Started", "Equipped", "Skinned", "BitsLite", "Bits", "Blood",
    "Magic", "BitsOff", "Unequipped", "PowerFx", "Ghosted", "Smoking", "Rewarded")

local function player() return world.Game.GetPlayer() end
local function quest(self) return rt.cast(self.MQkillDragon, "mqkilldragonscript") end

-- true when the run sits at `stage` and `secs` have passed; moves it to `next` first
local function due(self, stage, secs, next)
    if self.death ~= stage or self.deathClock < secs then return false end
    self.death = next
    self.deathClock = self.deathClock - secs
    return true
end

return function(C)
    C.__vars.TickRate = rt.float(0.1)
    C.__vars.death = Death.Idle
    C.__vars.deathClock = rt.stopwatch(0.0)
    C.__vars.absorber = rt.form("Actor")
    C.__vars.fireSound = rt.int(0)
    C.__vars.smolderSound = rt.int(0)

    local Waiting = rt.state(C, "deadandwaiting")
    local Dead = rt.state(C, "deaddisintegrated")

    function Waiting:OnBeginState()
        local q, p = quest(self), player()
        if self.DLC2ApocryphaLocation and self.DLC2ApocryphaWorld
            and (rt.call(p, "IsInLocation", self.DLC2ApocryphaLocation) or world.ObjectReference.GetWorldSpace(p) == self.DLC2ApocryphaWorld) then
            self:GotoState("deaddisintegrated")
            rt.call(q, "DeathSequence", self, nil, false)
        elseif rt.call(q, "ShouldMiraakAppear", self) and not self.MiraakAppeared then
            self:GotoState("deaddisintegrated")
            self.MiraakAppeared = true
            rt.call(q, "DeathSequence", self, nil, true)
        end
    end

    function Waiting:OnTick()
        if world.ObjectReference.GetDistance(self, self.player) > self.deathFXrange then return end
        self:GotoState("deaddisintegrated")
        rt.call(quest(self), "DeathSequence", self, nil, false)
    end

    function C:BeginDeathSequence(q, absorber)
        if self.death ~= Death.Idle then return end
        self.death, self.deathClock, self.absorber = Death.Started, 0.0, absorber
        world.ObjectReference.AddItem(self, q.DragonUnderskin, 1, false)
        world.VisualEffect.Play(q.FXDragonDeathLHandBits, self, 12.0, nil)
        world.VisualEffect.Play(q.FXDragonDeathRHandBits, self, 12.0, nil)
    end

    function Dead:OnTick()
        if self.death == Death.Idle then return end
        local q, a = quest(self), self.absorber
        local byPlayer = a == player()

        if due(self, Death.Started, 0.2, Death.Equipped) then
            world.Actor.EquipItem(self, q.DragonUnderskin, false, false)
        end
        if due(self, Death.Equipped, 0.5, Death.Skinned) then
            world.Actor.PlaySubGraphAnimation(self, "UnderSkinFadeOut")
            rt.call(q.WI, "PlayerIsCurrentlyAbsorbingPower", self)
            q.bIsAbsorbing = true
            world.EffectShader.Play(q.DragonHolesFXS, self, -1.0)
            world.Actor.PlaySubGraphAnimation(self, "SkinFadeOut")
            world.ImageSpaceModifier.Apply(q.DragonPowerAbsorbISM, 1.0)
            self.fireSound = world.Sound.Play(q.NPCDragonDeathSequenceFireLPM, self)
        end
        if due(self, Death.Skinned, 1.0, Death.BitsLite) then
            world.EffectShader.Play(q.DragonHolesBitsLiteFXS, self, -1.0)
        end
        if due(self, Death.BitsLite, 1.0, Death.Bits) then
            world.EffectShader.Play(q.DragonHolesBitsFXS, self, -1.0)
        end
        if due(self, Death.Bits, 3.75, Death.Blood) then
            world.Actor.PlaySubGraphAnimation(self, "BloodFade")
            world.VisualEffect.Play(q.FXDragonDeathRHandFire, self, 12.0, nil)
            world.VisualEffect.Play(q.FXDragonDeathLHandFire, self, 12.0, nil)
        end
        if due(self, Death.Blood, 1.0, Death.Magic) then
            world.EffectShader.Play(q.DragonHolesMagicFXS, self, -1.0)
            world.EffectShader.Stop(q.DragonHolesMagicFXS, self)
        end
        if due(self, Death.Magic, 0.25, Death.BitsOff) then
            world.EffectShader.Stop(q.DragonHolesBitsFXS, self)
            world.EffectShader.Stop(q.DragonHolesBitsLiteFXS, self)
            world.EffectShader.Stop(q.DragonHolesFXS, self)
        end
        if due(self, Death.BitsOff, 1.8, Death.Unequipped) then
            for _, armor in ipairs({ q.DragonBloodHeadFXArmor, q.DragonBloodTailFXArmor, q.DragonBloodWingLFXArmor, q.DragonBloodWingRFXArmor }) do
                if world.Actor.IsEquipped(self, armor) then world.Actor.UnequipItem(self, armor, false, false) end
            end
            world.VisualEffect.Play(q.DragonAbsorbEffect, self, 8.0, a)
            world.VisualEffect.Play(q.DragonAbsorbManEffect, a, 8.0, self)
            world.Sound.Play(q.NPCDragonDeathSequenceWind, self)
            world.Sound.Play(q.NPCDragonDeathSequenceExplosion, self)
        end
        if due(self, Death.Unequipped, 0.1, Death.PowerFx) then
            world.EffectShader.Play(q.DragonPowerAbsorbFXS, a, -1.0)
        end
        if due(self, Death.PowerFx, byPlayer and 2.0 or 0.0, Death.Ghosted) then
            world.Actor.SetGhost(self, true)
            world.Actor.ClearExtraArrows(self)
        end
        if due(self, Death.Ghosted, byPlayer and 4.0 or 3.0, Death.Smoking) then
            world.EffectShader.Stop(q.DragonPowerAbsorbFXS, a)
            world.Sound.StopInstance(self.fireSound)
            world.EffectShader.Play(q.DragonHolesSmokeFXS, self, -1.0)
            self.smolderSound = world.Sound.Play(q.NPCDragonDeathSequenceSmolderLPM, self)
        end
        if due(self, Death.Smoking, byPlayer and 4.0 or 0.0, Death.Rewarded) then
            if byPlayer then
                world.GlobalVariable.SetValue(q.DragonsAbsorbed, world.GlobalVariable.GetValue(q.DragonsAbsorbed) + 1.0)
                world.Actor.ModActorValue(a, "dragonsouls", q.VoicePointsReward + 0.0)
                if not world.Quest.IsStageDone(q.MQ104, 90) and world.Quest.IsRunning(q.MQ104) then world.Quest.SetCurrentStageID(q.MQ104, 90) end
            elseif rt.call(player(), "IsInLocation", q.DLC2ApocryphaLocation) then
                q.DLC2BossBattleScript = rt.cast(q.DLC2MQ06MiraakAlias, "dlc2mq06miraakbossbattle")
                rt.call(q.DLC2BossBattleScript, "MiraakStealsSoul")
            else
                rt.call(q.DLC2SoulSteal, "FinishStealingSoul")
            end
            rt.call(q, "TryMiraakMakeHisIntroduction", self)
            world.EffectShader.Stop(q.DragonHolesSmokeFXS, self)
            world.VisualEffect.Stop(q.DragonAbsorbEffect, self)
            world.VisualEffect.Stop(q.DragonAbsorbManEffect, a)
        end
        if due(self, Death.Rewarded, byPlayer and 4.0 or 0.0, Death.Idle) then
            world.Sound.StopInstance(self.smolderSound)
            self:AddToFaction(q.MQKillDragonFaction)
            world.EffectShader.Stop(q.DragonHolesLightFXS, self)
            rt.call(q.WI, "PlayerIsDoneAbsorbingPower", self)
            world.Actor.EquipItem(self, q.SkinDragonHider, true, false)
            q.bIsAbsorbing = false
        end
    end
end
