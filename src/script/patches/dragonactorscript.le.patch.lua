-- pex: deadandwaiting.onbeginstate 0aba135a
-- LE without Dragonborn: deadAndWaiting polled the player distance each second, then
-- MQKillDragonScript.DeathSequence waited through the death here, one run per dragon: a stage and a
-- stopwatch. The quest holds the art and the rewards; the soul always goes to the player.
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
    C.__vars.fireSound = rt.int(0)
    C.__vars.smolderSound = rt.int(0)

    local Waiting = rt.state(C, "deadandwaiting")
    local Dead = rt.state(C, "deaddisintegrated")

    function Waiting:OnBeginState()
        self:OnTick()
    end

    function Waiting:OnTick()
        if world.ObjectReference.GetDistance(self, self.player) > self.deathFXrange then return end
        self:GotoState("deaddisintegrated")
        rt.call(quest(self), "DeathSequence", self)
    end

    function C:BeginDeathSequence(q)
        if self.death ~= Death.Idle then return end
        self.death, self.deathClock = Death.Started, 0.0
        world.ObjectReference.AddItem(self, q.DragonUnderskin, 1, false)
        world.VisualEffect.Play(q.FXDragonDeathLHandBits, self, 12.0, nil)
        world.VisualEffect.Play(q.FXDragonDeathRHandBits, self, 12.0, nil)
    end

    function Dead:OnTick()
        if self.death == Death.Idle then return end
        local q, p = quest(self), player()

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
            world.VisualEffect.Play(q.DragonAbsorbEffect, self, 8.0, p)
            world.VisualEffect.Play(q.DragonAbsorbManEffect, p, 8.0, self)
            world.Sound.Play(q.NPCDragonDeathSequenceWind, self)
            world.Sound.Play(q.NPCDragonDeathSequenceExplosion, self)
        end
        if due(self, Death.Unequipped, 0.1, Death.PowerFx) then
            world.EffectShader.Play(q.DragonPowerAbsorbFXS, p, -1.0)
        end
        if due(self, Death.PowerFx, 2.0, Death.Ghosted) then
            world.Actor.SetGhost(self, true)
            world.Actor.ClearExtraArrows(self)
        end
        if due(self, Death.Ghosted, 4.0, Death.Smoking) then
            world.EffectShader.Stop(q.DragonPowerAbsorbFXS, p)
            world.Sound.StopInstance(self.fireSound)
            world.EffectShader.Play(q.DragonHolesSmokeFXS, self, -1.0)
            self.smolderSound = world.Sound.Play(q.NPCDragonDeathSequenceSmolderLPM, self)
        end
        if due(self, Death.Smoking, 4.0, Death.Rewarded) then
            world.GlobalVariable.SetValue(q.DragonsAbsorbed, world.GlobalVariable.GetValue(q.DragonsAbsorbed) + 1.0)
            world.Actor.ModActorValue(p, "dragonsouls", q.VoicePointsReward + 0.0)
            if not world.Quest.IsStageDone(q.MQ104, 90) and world.Quest.IsRunning(q.MQ104) then world.Quest.SetCurrentStageID(q.MQ104, 90) end
            world.EffectShader.Stop(q.DragonHolesSmokeFXS, self)
            world.VisualEffect.Stop(q.DragonAbsorbEffect, self)
            world.VisualEffect.Stop(q.DragonAbsorbManEffect, p)
        end
        if due(self, Death.Rewarded, 4.0, Death.Idle) then
            world.Sound.StopInstance(self.smolderSound)
            self:AddToFaction(q.MQKillDragonFaction)
            world.EffectShader.Stop(q.DragonHolesLightFXS, self)
            rt.call(q.WI, "PlayerIsDoneAbsorbingPower", self)
            world.Actor.EquipItem(self, q.SkinDragonHider, true, false)
            q.bIsAbsorbing = false
        end
    end
end
