-- CSStudioView 1.6.8 | Stellar Blade 1.5.0, UE4SS Lua
-- Equipment, shop, workshop and hair salon. No input bindings or file I/O.
local function log(s) print("[CSView] "..s.."\n") end
local function valid(x) return x and x:IsValid() end
local function name(x) return valid(x) and x:GetFName():ToString() or "-" end
-- Widget references live only in the current menu. Invalidate the entire
-- transaction before travel/destruction. Never retain a pawn, studio or mesh.

local function live(o)
    return valid(o) and not o:HasAnyFlags(0x18030) and not o:HasAnyInternalFlags(0x38000000)
end
-- The only cached engine objects are two class descriptors and the engine
-- GameplayStatics default object. Never cache an actor, mesh or material.
local refs={}
local function descriptor(path)
    local v=refs[path]
    if valid(v) and not v:HasAnyFlags(0x18000) and not v:HasAnyInternalFlags(0x38000000) then return v end
    v=StaticFindObject(path)
    if not valid(v) or v:HasAnyFlags(0x18000) or v:HasAnyInternalFlags(0x38000000) then
        refs[path]=nil
        return
    end
    refs[path]=v
    return v
end
local meshPath="/Script/Engine.SkeletalMeshComponent"
local staticsPath="/Script/Engine.Default__GameplayStatics"

-- The current view is the sole owner of a widget wrapper. A queued closure
-- carries numeric tickets only. Native setters can synchronously close UMG.
local active,pass,ready=nil,nil,false
-- Field snapshots contain only numbers, strings and child indices. They
-- cannot be turned back into UObjects. Always resolve from today's pawn.
local field,revision,passRevision={},0,0
local signals={}
-- Count actual shortcuts, not just a non-empty cache. A material hit is a
-- source GetMaterial call avoided. Confirmation passes are counted separately.
local function stats()
    return {paths=0,rebuilt=0,hits=0,reads=0,checks=0,copies=0}
end
local function reportCache(s,why)
    local m=s and s.metrics
    if not m or m.paths+m.rebuilt+m.hits+m.reads==0 then return end
    log("cache "..s.kind.." "..why.." rev="..revision..
        " pathHits="..m.paths.." rebuilds="..m.rebuilt..
        " materialHits="..m.hits.." sourceReads="..m.reads..
        " confirmReads="..m.checks.." materialCopies="..m.copies)
    s.metrics=stats()
    s.reported=true
end
local function invalidate(structure)
    revision=revision+1
    if structure then field.routes=nil end
end
local aborted={}
local function checkpoint()
    if not ready or not pass or pass~=active or revision~=passRevision or not live(pass.widget) then
        error(aborted,0)
    end
end
local function change(c,method,...)
    checkpoint()
    if not live(c) then error(aborted,0) end
    if method=="SetSkeletalMesh" then c:SetSkeletalMesh(...)
    elseif method=="SetMaterial" then c:SetMaterial(...)
    elseif method=="SetVisibility" then c:SetVisibility(...)
    else error(aborted,0) end
    checkpoint()
    if not live(c) then error(aborted,0) end
end
local function same(a,b)
    return valid(a) and valid(b) and a:GetAddress()==b:GetAddress()
end
local reports=0
local function mirror(src,dst)
    if not live(src) or not live(dst) or same(src,dst) then return end
    local mesh=src.SkeletalMesh
    if not live(mesh) then return end
    local previous=dst.SkeletalMesh
    if valid(previous) and not live(previous) then return end
    local changed=not same(mesh,previous)
    if changed then
        change(dst,"SetSkeletalMesh",mesh,false)
        if not live(src) or not live(mesh) or not same(mesh,dst.SkeletalMesh) then return end
    end
    local count=math.min(src:GetNumMaterials(),dst:GetNumMaterials(),64)
    local key=src:GetAddress()
    local cached=field.slots and field.slots[key]
    local reuse=cached and cached.rev==revision and cached.mesh==mesh:GetAddress()
        and cached.count==count and not pass.confirm
    local record=reuse and cached or {rev=revision,mesh=mesh:GetAddress(),count=count}
    local copied=0
    for i=0,count-1 do
        if not live(src) or not live(dst) or not live(mesh) then return end
        local old=dst:GetMaterial(i)
        -- Only skip a read when the preview already has the recorded material.
        -- On a mismatch never write a stored value; ask the live field mesh.
        local m=pass.metrics
        if reuse and live(old) and old:GetAddress()==cached[i] then
            m.hits=m.hits+1
        else
            m.reads=m.reads+1
            if pass.confirm then m.checks=m.checks+1 end
            local material=src:GetMaterial(i)
            if live(material) then
                record[i]=material:GetAddress()
                if (not valid(old) or live(old)) and not same(material,old) then
                    change(dst,"SetMaterial",i,material)
                    copied=copied+1
                    m.copies=m.copies+1
                end
            else record[i]=nil end
        end
    end
    if field.slots and passRevision==revision then field.slots[key]=record end
    if reports<16 and live(mesh) and (changed or copied>0) then
        reports=reports+1
        log(name(dst).." -> "..name(mesh).." materials="..copied.."/"..count)
    end
end

-- Names observed on this build. Only walk components still owned by the actor.
local fieldNames={SBAccSlot1="ears",SBHair="hair",Mesh_Face="face",SBPonytail="tail",SBPonytailShort="short"}
local menuNames={Mesh_Acc1="ears",Mesh_Acc2="eyes",Mesh_Frindge="hair",Mesh_Face_Jali="face",Mesh_Ponytail="tail"}
local function collect(actor,keys,route,guard)
    local parts,seen,visited={},{},0
    local meshClass=descriptor(meshPath)
    if guard then guard() end
    if not valid(meshClass) then return parts end
    local function walk(c,depth,node)
        if guard then guard() end
        if visited>=192 or depth>5 or not live(c) or seen[c:GetAddress()] then return end
        visited=visited+1
        seen[c:GetAddress()]=true
        local owner=c:GetOwner()
        if guard then guard() end
        if not same(owner,actor) then return end
        local slot=keys[name(c)]
        if slot and c:IsA(meshClass) then
            parts[slot]=c
            if node then node.slot=slot end
        end
        local n=c:GetNumChildrenComponents()
        if guard then guard() end
        if node then node.id=c:GetAddress();node.n=n end
        for i=0,math.min(n,48)-1 do
            local child=node and {index=i}
            if walk(c:GetChildComponent(i),depth+1,child) and node then node[#node+1]=child end
        end
        return node and (node.slot or #node>0)
    end
    if live(actor) then walk(actor.RootComponent,0,route) end
    return parts
end
local function sourceParts(player,staged,guard)
    if not live(player) then return {} end
    local world=player:GetWorld()
    if guard then guard() end
    if not live(world) then return {} end
    local pid,wid=player:GetAddress(),world:GetAddress()
    local cache=staged or field
    if cache.pid~=pid or cache.wid~=wid then
        if staged then return {} end
        cache={pid=pid,wid=wid,slots={}}
        field=cache
    end
    local parts={}
    local function follow(c,node)
        if guard then guard() end
        if not live(c) or c:GetAddress()~=node.id or not same(c:GetOwner(),player) then return false end
        if guard then guard() end
        if node.slot then
            if fieldNames[name(c)]~=node.slot then return false end
            parts[node.slot]=c
        end
        if #node>0 then
            if c:GetNumChildrenComponents()~=node.n then return false end
            if guard then guard() end
            for _,link in ipairs(node) do
                if not follow(c:GetChildComponent(link.index),link) then return false end
            end
        end
        return true
    end
    if cache.routes and follow(player.RootComponent,cache.routes) then
        if pass then pass.metrics.paths=pass.metrics.paths+1 end
        return parts,"hit"
    end
    if guard then guard() end
    if pass then pass.metrics.rebuilt=pass.metrics.rebuilt+1 end
    local route={}
    parts=collect(player,fieldNames,route,guard)
    cache.routes=parts.face and parts.hair and route or nil
    cache.slots={}
    return parts,"rebuilt"
end
local function visible(c)
    return live(c) and live(c.SkeletalMesh) and c:IsVisible() and not c.bHiddenInGame
end
-- Empty field slots hide the corresponding menu-only preview. Never clear a
-- mesh on the player or feed item selection changes back into CNS.
local function accessory(field,preview)
    if not live(preview) or (valid(field) and not live(field)) or same(field,preview) then return end
    local show=visible(field) and true or false
    if show then mirror(field,preview) end
    if live(preview) and preview:IsVisible()~=show then
        change(preview,"SetVisibility",show,false)
        if reports<16 and live(preview.SkeletalMesh) then
            reports=reports+1
            log(name(preview).." visible="..tostring(show).." field="..name(field))
        end
    end
end
local function syncAccessories(player,studio,from,to)
    if not live(player) or not live(studio) then return end
    accessory(from.ears,to.ears)
    if not live(player) or not live(studio) or not live(to.eyes) then return end
    -- Same face accessory lookup as DekCNS. Eye colours are on the face.
    local glasses=player:GetSBSkeletalMeshComponent(10)
    checkpoint()
    if not valid(glasses) or (live(glasses) and same(glasses:GetOwner(),player)) then
        accessory(glasses,to.eyes)
    end
end
local function attached(w)
    if w:IsInViewport() then return true end
    local parent=w:GetParent()
    return live(parent) and parent:IsVisible()
end
local function listing(equip)
    local list=equip.WB_Equip_Inven
    return live(list) and list:IsVisible()
end

-- Adam and Lily have their own models. The hidden fringe can still leave
-- a black silhouette, so detach only Eve's preview hair while she is hidden.
-- The next visible Eve update repopulates the mesh from the current pawn.
local function clearHair(studio,c,expected)
    if not live(c) or name(c)~=expected or not same(c:GetOwner(),studio)
       or not live(c.SkeletalMesh) then return end
    local old=name(c.SkeletalMesh)
    change(c,"SetSkeletalMesh",nil,false)
    if reports<16 then
        log(expected.." offstage "..old.." -> "..name(c.SkeletalMesh))
        reports=reports+1
    end
end
local function sync(studio,player,equip,browsing)
    if not live(player) or name(player:GetClass())~="CH_P_EVE_01_Blueprint_C" then return end
    if name(studio:GetClass())~="BP_Studio_GameMenu_C" then return end
    local body=studio.MeshBody
    if not live(body) or name(body)~="Mesh_Body" or not same(body:GetOwner(),studio) then return end
    if not visible(body) then
        if visible(studio.Adam_Mesh_Body) or visible(studio.Lily_Mesh_Body) then
            clearHair(studio,studio.Mesh_Frindge,"Mesh_Frindge")
            clearHair(studio,studio.Mesh_Ponytail,"Mesh_Ponytail")
        end
        return
    end
    local src=player.Mesh
    if not live(src) or not same(src:GetOwner(),player) or not live(src.SkeletalMesh) then return end
    local preview=browsing or listing(equip)
    if not preview and (field.checkGear or pass.checkGear) then
        field.routes=nil
        field.checkGear,pass.checkGear=nil,nil
    end
    local from=sourceParts(player)
    local to=collect(studio,menuNames)
    if not live(to.face) or not live(to.face.SkeletalMesh) then return end
    if not preview then mirror(src,body) end
    mirror(from.face,to.face)
    mirror(from.hair,to.hair)
    if live(from.tail) then
        accessory(visible(from.short) and from.short or from.tail,to.tail)
    end
    if not preview then syncAccessories(player,studio,from,to) end
end
local root="/Game/Art/UI/Widget/GameMenu/"
local function bp(p)
    return p.."."..p:match("([^/]+)$").."_C"
end
local master=bp(root.."WB_GameMenu_Master")
local equipment=bp(root.."Equip/WB_Equip_Set")
local inventory=bp(root.."Equip/WB_Equip_Inven")
local store=bp(root.."Shop/WB_Shop_Set")
local detailClass=bp(root.."Shop/WB_Shop_SelectDetail")
local grid=bp(root.."Shop/WB_ShopGridList")
local workshop=bp(root.."WB_WorkShop_Master")
local nano=bp(root.."WorkShop/WB_NanoSuit_Set")
local nanoDetail=bp(root.."WorkShop/WB_NanoSuit_Detail")
local enhance=bp(root.."WorkShop/WB_Enhance_CharacterSet")
local spine=bp(root.."WorkShop/WB_Enhance_Set")
local salonPath="/Game/Art/UI/Widget/HairSalon/"
local salon=bp(salonPath.."WB_HairSalon_Master")
local salonGrid=bp(salonPath.."WB_HairSalonGridList")
local salonDetail=bp(salonPath.."WB_HairSalon_SelectDetail")
local stage=bp("/Game/GameDesign/Level/Studio/BP_Studio_GameMenu")

local menuKind="WB_GameMenu_Master_C"
local roots={[menuKind]=master,WB_Shop_Set_C=store,WB_WorkShop_Master_C=workshop,WB_HairSalon_Master_C=salon}
local bound,candidates,trace={},{},{}
local function closing(event)
    return event=="Destruct" or event=="EventReleaseWidget"
end
local function safe(fn,...)
    local ok,msg=pcall(fn,...)
    if not ok then log("event skipped: "..tostring(msg)) end
end
local function once(msg)
    if not trace[msg] then trace[msg]=true;log(msg) end
end
-- Never append to UE4SS's game-thread queue from a callback we are running.
-- A synchronous UI notification can also arrive during a native mesh write.
-- Jobs carry only tokens and revalidate them on the game thread.
local inJob=false
local function submit(job)
    local function enqueue()
        ExecuteInGameThread(function()
            inJob=true
            local ok,err=pcall(job)
            inJob=false
            if not ok then log("game thread job failed: "..tostring(err)) end
        end)
    end
    if inJob then ExecuteWithDelay(16,enqueue) else enqueue() end
end
local function actors(widget)
    local world=widget:GetWorld()
    if not live(world) then return end
    local gs=descriptor(staticsPath)
    local cls=descriptor(stage)
    if not valid(gs) or not valid(cls) then once("studio class unavailable");return end
    local pc=widget:GetOwningPlayer()
    if not live(pc) then pc=gs:GetPlayerController(widget,0) end
    if not live(pc) or not same(world,pc:GetWorld()) then return end
    local player=pc.Pawn
    if not live(player) or not same(world,player:GetWorld()) then return end
    local studio=gs:GetActorOfClass(widget,cls)
    if not live(studio) or not same(world,studio:GetWorld()) then
        once("waiting for preview actor");return
    end
    return studio,player
end
local function owner(w,kind)
    -- In a UMG tree the root owns a WidgetTree, which owns its children.
    for i=1,9 do
        if not live(w) then return end
        if name(w:GetClass())==(kind or "WB_GameMenu_Master_C") then return w end
        w=w:GetOuter()
    end
end
local function shown(w,kind)
    return live(w) and name(w:GetClass())==kind and w:IsVisible()
end
local function tag(v)
    if not v then return "-" end
    return type(v)=="string" and v or v:ToString()
end
local costumeSeq={Shop_Costume_Loop=true,Shop_AccessoryToCostume=true,Shop_ObjectToCostume=true}
local accessorySeq={Shop_Accessory_Loop=true,Shop_CostumeToAccessory=true,Shop_ObjectToAccessory=true}
-- WB_Shop_SelectDetail on 1.5.0 sends 4,21,24 to the same Costume
-- branch. Require the live scene as well so stale transitions cannot turn
-- an information purchase into a preview. Never use the item ID alone.
local costumeItems={[4]=true,[21]=true,[24]=true}
local function shopView(w)
    local popup=w.WB_Shop_Popup
    if live(popup) and popup:IsVisible() then return nil,"purchase popup" end
    local d=w.WB_Shop_SelectDetail
    if not shown(d,"WB_Shop_SelectDetail_C") then return nil,"waiting for detail" end
    local kind,seq,value=tag(d.StudioCategory),tag(d.SeqTag),d.ItemCategory
    local waiting=kind=="None" or kind=="-"
    if (kind=="Costume" or (waiting and costumeSeq[seq])) and costumeItems[value]
        and not seq:match("^Shop_CostumeTo") then return "shop costume" end
    -- Both accessories share one scene. Leave both accessory slots to the game.
    if (kind=="Accessory" or (waiting and accessorySeq[seq])) and (value==22 or value==23)
        and not seq:match("^Shop_AccessoryTo") then return "shop accessory" end
    return nil,"item="..tostring(value).." scene="..kind.." sequence="..seq
end
local function salonView(w)
    if shown(w.WB_HairSalon_SelectDetail,"WB_HairSalon_SelectDetail_C")
        or shown(w.WB_GridList,"WB_HairSalonGridList_C") then
        return "hair salon"
    end
    return nil,"waiting for salon selection"
end
local function workshopView(w)
    if shown(w.WB_Enhance_DronSet,"WB_Enhance_DroneSet_C") then return nil,"drone" end
    if shown(w.WB_Craft_NanoSuit,"WB_NanoSuit_Set_C") then return "workshop nanosuit" end
    if shown(w.WB_Enhance_Exospine,"WB_Enhance_Set_C") then return "workshop exospine" end
    if shown(w.WB_Enhance_Set,"WB_Enhance_CharacterSet_C") then return "workshop Eve" end
    return nil,"waiting for Eve tab"
end
local function owns(actor,c,expected)
    return live(c) and name(c)==expected and same(c:GetOwner(),actor)
end
local function shopApply(viewState)
    local w,shopKind=viewState.widget,viewState.kind
    local view,why
    if shopKind=="WB_Shop_Set_C" then view,why=shopView(w)
    elseif shopKind=="WB_HairSalon_Master_C" then view,why=salonView(w)
    else view,why=workshopView(w) end
    if not view then return why end
    local studio,player=actors(w)
    if not studio or name(studio:GetClass())~="BP_Studio_GameMenu_C"
        or name(player:GetClass())~="CH_P_EVE_01_Blueprint_C" then return "waiting for studio and Eve" end
    local body=studio.MeshBody
    if not owns(studio,body,"Mesh_Body") or not visible(body) or same(player.Mesh,body)
        or visible(studio.Lily_Mesh_Body) or visible(studio.Adam_Mesh_Body) then return "Eve hidden" end
    local inSalon=shopKind=="WB_HairSalon_Master_C"
    local face,hair,tail=studio.Mesh_Face_Jali,studio.Mesh_Frindge,studio.Mesh_Ponytail
    if not live(face) or (not inSalon and not live(hair)) then
        local parts=collect(studio,menuNames)
        face,hair,tail=parts.face,parts.hair,parts.tail
    end
    if not owns(studio,face,"Mesh_Face_Jali") or (not inSalon and not owns(studio,hair,"Mesh_Frindge"))
        or not live(face.SkeletalMesh) then return "preview head unavailable" end
    if inSalon and field.checkGear then
        field.routes=nil
        field.checkGear=nil
    end
    local src=sourceParts(player)
    checkpoint()
    if not owns(player,src.face,"Mesh_Face") or not live(src.face.SkeletalMesh) then
        return "field face unavailable"
    end
    -- Hairstyle, dye and ponytail are live previews, including during a swap
    -- where the field hair may be temporarily absent.
    if inSalon then
        mirror(src.face,face)
        if not live(face) or not live(src.face) or not same(face.SkeletalMesh,src.face.SkeletalMesh) then return "face not ready" end
        if not live(player) or not live(studio) then return "waiting for studio and Eve" end
        local suit=player.Mesh
        if not live(suit) or not same(suit:GetOwner(),player) or not live(suit.SkeletalMesh)
            or not same(body,studio.MeshBody) or not visible(body) or same(suit,body) then
            return "salon outfit unavailable"
        end
        mirror(suit,body)
        if not live(body) or not live(suit) or not same(body.SkeletalMesh,suit.SkeletalMesh) then
            return "salon outfit not ready"
        end
        -- A suit change can rebuild the preview slots. Resolve them only afterwards.
        if not live(studio) or not same(body,studio.MeshBody) or not owns(studio,body,"Mesh_Body")
            or not live(player) or not same(suit,player.Mesh) then return "salon model changed" end
        local slots=collect(studio,menuNames,nil,checkpoint)
        syncAccessories(player,studio,src,slots)
        once("hair salon: face and outfit synced, accessories checked, hairstyle and dye untouched")
        return
    end
    if not owns(player,src.hair,"SBHair") or not live(src.hair.SkeletalMesh) then return "field hair unavailable" end
    mirror(src.face,face)
    mirror(src.hair,hair)
    if owns(studio,tail,"Mesh_Ponytail") and live(src.tail) then
        accessory(visible(src.short) and src.short or src.tail,tail)
    end
    if not live(face) or not live(src.face) or not same(face.SkeletalMesh,src.face.SkeletalMesh) or not live(hair) or not live(src.hair) or not same(hair.SkeletalMesh,src.hair.SkeletalMesh) then
        return "head not ready"
    end
    once(view..": face and hair synced")
end

local function perform(s)
    local w=s.widget
    if not shown(w,s.kind) or not attached(w) then
        -- Drop the wrapper. Only a new UI event can restore this view.
        if active==s then
            if live(w) then candidates[s.kind]=s.key end
            active=nil
        end
        return
    end
    if s.kind~=menuKind then return shopApply(s) end
    local equip=w.WB_Equip_Set
    if not shown(equip,"WB_Equip_Set_C") then return end
    local studio,player=actors(w)
    if not studio then return end
    checkpoint()
    once("equipment preview active")
    sync(studio,player,equip,s.browsing)
end

-- Coalesce bursts. Keep one confirmation after a successful shop/console
-- update. Only run the long retry if the model still hasn't settled.
-- Stale timers can neither queue a write nor retain a widget.
local ticket=0
local menuDelays={45,45,210,400}
local otherDelays={65,75,510}
local function queue(id,step)
    if not active or active.id~=id then return end
    active.pending=true
    submit(function()
        local s=active
        if not ready or not s or s.id~=id then return end
        s.pending=false
        s.cooling=false
        if step==1 and s.dirty then step=0 end
        s.dirty=false
        if step~=1 then
            s.confirm=step>=2 or (not s.checked and field.warmed~=revision)
            if step>=2 and s.gearPending then
                -- An empty slot can gain a new child on a previously
                -- unrelated branch after the equip animation finishes.
                s.checkGear=true
                if step==#menuDelays then s.gearPending=nil end
            end
            pass,passRevision=s,revision
            local ok,msg=pcall(perform,s)
            pass=nil
            if ok and not msg then s.checked=true;field.warmed=nil end
            if active~=s then return end
            if not ok then
                if msg~=aborted then
                    once(s.kind.." update skipped: "..tostring(msg))
                    active=nil
                end
                return
            end
            if msg then once(s.kind.." "..msg) end
            if not s.reported then reportCache(s,"first")
            elseif step==2 or s.metrics.rebuilt>0 or s.metrics.paths>=30 then
                reportCache(s,"summary")
            end
            if step==2 and s.kind~=menuKind and not msg then return end
        end
        local delay=(s.kind==menuKind and menuDelays or otherDelays)[step+1]
        if not delay then return end
        s.cooling=step==0
        local ok,err=pcall(ExecuteWithDelay,delay,function()
            if active and active.id==id then safe(queue,id,step+1) end
        end)
        if not ok then s.cooling=false;log("timer unavailable: "..tostring(err)) end
    end)
end
local function pulse()
    local s=active
    if not ready or not s then return end
    if s.cooling then s.dirty=true;return end
    if s.pending then return end
    ticket=ticket+1
    s.id=ticket
    queue(ticket,0)
end
local function release(w)
    if not w then reportCache(active,"close");active=nil;candidates={};return end
    local key=w:GetAddress()
    for kind,k in pairs(candidates) do if k==key then candidates[kind]=nil end end
    if active and active.key==key then
        reportCache(active,"close")
        -- A purchase may equip an accessory after the popup has gone away.
        -- Do not infer ownership from a shop selection or import its preview.
        if active.kind=="WB_Shop_Set_C" or active.kind=="WB_WorkShop_Master_C" then
            field.checkGear=true
        end
        active=nil
    end
end
-- Candidates contain addresses, never wrappers. Allocation of a background
-- screen cannot evict the visible one. Closing removes the pending address.
local function activate(event,w,child)
    if not live(w) then return end
    local kind,key=name(w:GetClass()),w:GetAddress()
    local path=roots[kind]
    if not path or not bound[path..(path==salon and ":EventReleaseWidget" or ":Destruct")] then return end
    local sameRoot=active and active.kind==kind and active.key==key
    local opening=not child and (event=="Construct" or event=="EventInitWidget")
    if not sameRoot and not opening and candidates[kind]~=key then return end
    if child and active and not sameRoot then return end
    if not sameRoot and child and event=="Construct" then return end
    if not shown(w,kind) or not attached(w) then
        if opening then candidates[kind]=key end
        return
    end
    if active and not sameRoot then
        if kind==menuKind and active.kind~=menuKind then return end
        if not opening and event~="PlayShow"
            and event~="EventFirstWidgetFocus" and event~="OnEnterFinish" then return end
    end
    if not sameRoot then
        reportCache(active,"switch")
        active={widget=w,kind=kind,key=key,browsing=false,metrics=stats()}
        once(kind.." active via "..event)
    elseif opening then active.browsing=false end
    candidates[kind]=nil
    return active
end
local function screen(event,w)
    if activate(event,w,false) then pulse() end
end
local shopEvent=screen
local function equipmentEvent(event,w)
    if active and active.kind~=menuKind then return end
    if not active and not candidates[menuKind] then return end
    local parent=owner(w,menuKind)
    if not parent then return end
    local s=activate(event,parent,true)
    if not s then return end
    if event=="InvenOpen" then s.browsing=true end
    if event=="InvenClose" or (event=="InvenChange" and not s.browsing) then
        -- A highlight is never an equip confirmation. Re-read the real
        -- pawn on exit, including cancel and empty accessory slots.
        invalidate(true)
        s.gearPending=true
    end
    if event=="InvenClose" or event=="FinishIn" then s.browsing=false end
    pulse()
end
local function detailEvent(event,w)
    if active and active.pending and not active.cooling then return end
    if not live(w) then return end
    local child=name(w:GetClass())
    local kind=child:match("^WB_Shop") and "WB_Shop_Set_C"
        or child:match("^WB_HairSalon") and "WB_HairSalon_Master_C" or "WB_WorkShop_Master_C"
    if active and active.kind~=kind then return end
    if not active and not candidates[kind] then return end
    local parent=owner(w,kind)
    if parent and activate(event,parent,true) then pulse() end
end
local function stageEvent(event)
    if not active then return end
    if active.kind~=menuKind and (event=="SetupLily" or event=="SetupAdam") then return end
    pulse()
end
-- CNS 2.2 exports. These callbacks only observe changes. Do not consume
-- CNS's refresh flag, modify its data, or treat a hovered item as equipped.
local cns=bp("/Game/Mods/DekCNS_P/ModActor")
local cnsUI=bp("/Game/Mods/DekCNS_P/Widgets/WB_CustomNanoSootUI")
local snapshotKeys={"body","face","hair","tail","short","ears","eyes"}
local function different(a,b)
    if not a or not b then return a~=b end
    if a.mesh~=b.mesh or a.count~=b.count or a.visible~=b.visible then return true end
    for i=0,a.count-1 do if a[i]~=b[i] then return true end end
    return false
end
local function signalSummary()
    local list={}
    for ev,n in pairs(signals) do list[#list+1]=ev.."="..n end
    table.sort(list)
    return #list==0 and "none" or table.concat(list,",")
end
-- Only a CNS UI close can request a snapshot. Stage the route as well as
-- material IDs locally. Reentrant callbacks must never publish into a new map.
local function warmField(ctx,rev,previous)
    if pass or not ctx then return end
    local function current()
        if not ready or revision~=rev or field~=previous then error(aborted,0) end
    end
    local origin=ctx:get()
    current()
    if not live(origin) then return end
    local pc=origin:GetOwningPlayer()
    current()
    if not live(pc) then return end
    local world=origin:GetWorld()
    current()
    if not live(world) or not same(pc:GetWorld(),world) then return end
    current()
    local player=pc.Pawn
    if not live(player) or not same(player:GetWorld(),world) then return end
    local root,body
    local function guard()
        current()
        if not live(pc) or not same(pc.Pawn,player) or not live(player) then error(aborted,0) end
        if root and (not same(player.RootComponent,root) or not same(player.Mesh,body)) then error(aborted,0) end
    end
    guard()
    if name(player:GetClass())~="CH_P_EVE_01_Blueprint_C" then return end
    guard()
    root,body=player.RootComponent,player.Mesh
    if not live(root) or not live(body) or not live(body.SkeletalMesh) then return end
    local staged={pid=player:GetAddress(),wid=world:GetAddress(),checkGear=previous.checkGear}
    local old
    if previous.pid==staged.pid and previous.wid==staged.wid then
        staged.routes=previous.routes
        old=previous.snapshot
    end
    local parts,pathResult=sourceParts(player,staged,guard)
    guard()
    if not pathResult or not staged.routes then return end
    parts.body=body
    local function intact(c)
        guard()
        if not live(c) or not live(c.SkeletalMesh) then return false end
        local owner=c:GetOwner()
        guard()
        return same(owner,player)
    end
    if not intact(body) or not intact(parts.face) or not intact(parts.hair) then return end
    parts.eyes=player:GetSBSkeletalMeshComponent(10)
    guard()
    local snapshot,changes,slots={},{},{}
    local total=0
    for _,key in ipairs(snapshotKeys) do
        local v=parts[key]
        local required=key=="body" or key=="face" or key=="hair"
        if intact(v) then
            local mesh=v.SkeletalMesh
            local n=v:GetNumMaterials()
            guard()
            if n>64 or (required and n<1) then return end
            if not live(v) or not live(mesh) or not same(v.SkeletalMesh,mesh) then return end
            local slot={rev=rev,mesh=mesh:GetAddress(),count=n,visible=visible(v)}
            guard()
            for i=0,n-1 do
                if not live(v) or not same(v.SkeletalMesh,mesh) then return end
                local mat=v:GetMaterial(i)
                guard()
                if live(mat) then slot[i]=mat:GetAddress()
                elseif required then return end
            end
            if not live(v) or not same(v.SkeletalMesh,mesh) then return end
            slots[v:GetAddress()]=slot
            local copy={mesh=slot.mesh,count=n,visible=slot.visible}
            for i=0,n-1 do copy[i]=slot[i] end
            snapshot[key]=copy
            total=total+1
        elseif required then return end
        if different(old and old[key],snapshot[key]) then
            changes[#changes+1]=key.."="..(snapshot[key] and name(v.SkeletalMesh) or "absent")
        end
    end
    guard()
    if not live(world) or not same(pc:GetWorld(),world) then return end
    guard()
    if not same(player:GetWorld(),world) then return end
    guard()
    if not same(root,player.RootComponent) or not same(body,player.Mesh) then return end
    for key,slot in pairs(snapshot) do
        local v=parts[key]
        if not intact(v) or v.SkeletalMesh:GetAddress()~=slot.mesh then return end
    end
    local message="CNS cache refresh via WhenOnClose rev="..rev.." path="..pathResult..
        " slots="..total.." body="..name(body.SkeletalMesh)..
        (old and " changed=" or " baseline=")..(#changes>0 and table.concat(changes,",") or "none")..
        " signals="..signalSummary()
    guard()
    staged.slots,staged.snapshot,staged.warmed=slots,snapshot,rev
    field,signals=staged,{}
    log(message)
    return true
end
local function cnsEvent(event,ctx)
    if not ready then return end
    if event=="OnPlayerPawnDestroyed" then
        active,candidates,field,signals=nil,{},{},{}
        invalidate(true)
        log("CNS cache reset via "..event)
        return
    end
    if event=="SetupPlayerPawnBindings" then
        -- No context resolution, actor traversal, timer or preview pulse on spawn.
        field,signals={},{}
        invalidate(true)
        log("CNS cache reset via SetupPlayerPawnBindings (lazy)")
        return
    end
    local close=event=="WhenOnClose"
    invalidate(event~="UpdateOutfitConfiguration" and event~="OnConfigurableOptionChanged" and not close)
    if close then
        local rev,previous=revision,field
        previous.warmed=nil
        local ok,done=pcall(warmField,ctx,rev,previous)
        if not ok or not done then
            if not ready or rev~=revision or field~=previous then return end
            previous.routes,previous.slots=nil,{}
            local reason=ok and "player not ready" or (done==aborted and "player replaced" or tostring(done))
            log("CNS cache refresh deferred via "..event.." rev="..rev..
                " signals="..signalSummary().." reason="..reason)
            return
        end
    else
        signals[event]=(signals[event] or 0)+1
        local count=signals[event]
        if count==1 or event=="OnOutfitButtonClicked" or event=="UpdateActiveOutfit" or count%50==0 then
            log("CNS signal "..event.." count="..count.." rev="..revision)
        end
    end
    -- Several applications may belong to a single preset. No polling in
    -- the field. Recheck only if there is an actual preview to update.
    if active then pulse() end
end
-- Bind exported Blueprint events. Some packages first load when their UI
-- is constructed. Register on the game thread and retry only on creation.
local groups={
    {cns,cnsEvent,{"SetupPlayerPawnBindings","ApplyCustomMesh","UpdateOutfitConfiguration",
        "RemoveCustomOutfit","SelectNanosuitPreset","SelectNanosuitPresetByName","OnPlayerPawnDestroyed","UpdateActiveOutfit"}},
    {cnsUI,cnsEvent,{"WhenOnClose","OnOutfitButtonClicked","OnConfigurableOptionChanged"}},
    {master,screen,{"Destruct","Construct","EventFirstWidgetFocus"}},
    {store,shopEvent,{"Destruct","Construct","PlayShow","PlaySequence","FinishFadeAnim","EventNotification"}},
    {detailClass,detailEvent,{"EventNotification"}},
    {grid,detailEvent,{"EventWidgetGroupFocusChanged"}},
    {workshop,shopEvent,{"Destruct","Construct","EventNotification","EventFirstWidgetFocus","OnReachEndOfAnimation_Craft"}},
    {nano,detailEvent,{"Construct","EventNotification"}},
    {nanoDetail,detailEvent,{"EventNotification","SetMaterialData"}},
    {enhance,detailEvent,{"EventFirstWidgetFocus","EventWidgetGroupFocusChanged"}},
    {spine,detailEvent,{"EventNotification"}},
    {salon,shopEvent,{"EventReleaseWidget","EventInitWidget","OnEnterFinish","EventNotification"}},
    {salonGrid,detailEvent,{"EventWidgetGroupFocusChanged"}},
    {salonDetail,detailEvent,{"EventNotification","PlayUpdateAni"}},
    {equipment,equipmentEvent,{"Construct","FinishIn","PlayShow","InvenOpen","InvenClose","InvenChange","FinishTransitionFade","EventFirstWidgetFocus"}},
    {inventory,equipmentEvent,{"ChangeList","EventWidgetGroupFocusChanged"}},
    {stage,stageEvent,{"SetupEve","SetupAdam","SetupLily","NotifyBP_SetupTarget","ApplyMeshInfo"}}
}
local function bind(path,fn,event)
    local full=path..":"..event
    if bound[full] then return true end
    -- RegisterHook already resolves the full path. Avoid running a second
    -- global name search for every exported event.

    local function dispatch(ctx)
        if not ready then return end
        if fn==cnsEvent then safe(fn,event,ctx);return end
        if fn==stageEvent then
            if not pass then safe(fn,event) end
            return
        end
        local ok,w=pcall(function() return ctx:get() end)
        if closing(event) then
            if not pcall(release,ok and w or nil) then release(nil) end
            return
        end
        if not ok or not w then return end
        -- Accept a new opening even when the previous setter is unwinding.
        -- Its job is deferred by submit; ignore feedback from our own write.
        if pass and active==pass and fn~=screen then return end
        if pass and active==pass and w:GetAddress()==pass.key then return end
        safe(fn,event,w)
    end
    local ok,res=pcall(RegisterHook,full,dispatch)
    if not ok or not res or res==-1 then once("unavailable: "..full);return false end
    bound[full]=true
    return true
end
-- During late loading only touch the family of the widget that actually
-- appeared. A shop and a salon can share a package without sharing a view.
local generation=0
local families,byClass={},{}
local parents={
    [equipment]=master,[inventory]=master,
    [detailClass]=store,[grid]=store,
    [nano]=workshop,[nanoDetail]=workshop,[enhance]=workshop,[spine]=workshop,
    [salonGrid]=salon,[salonDetail]=salon
}
for _,group in ipairs(groups) do
    local path,fn,events=group[1],group[2],group[3]
    local rootPath=parents[path] or path
    local family=families[rootPath]
    if not family then
        family={path=rootPath,label=rootPath:match("([^%.]+)$"),list={}}
        families[rootPath]=family
    end
    byClass[path:match("([^%.]+)$")]=family
    for _,event in ipairs(events) do
        local list=family.list
        list[#list+1]={path,fn,event,path..":"..event}
    end
end
local function startFamily(f,id)
    if id~=generation or not ready or f.done then return end
    local list=f.list
    local index,success=0,0
    local function nextHook()
        index=index+1
        local h=list[index]
        if bound[h[4]] or bind(h[1],h[2],h[3]) then success=success+1 end
    end
    local function finish()
        f.busy=false
        f.done=success==#list
        once("hooks "..f.label.." family "..success.."/"..#list)
    end
    -- Both lifecycle events must be ready before UMG calls Construct.
    -- All other shop/console/salon events are registered one at a time.
    -- Only scalar generation and static binding data survive the delay.
    local function later()
        if id~=generation or not ready then return end
        while index<#list and bound[list[index+1][4]] do nextHook() end
        if index==#list then finish();return end
        local ok=pcall(ExecuteWithDelay,75,function()
            if id~=generation or not ready then return end
            submit(function()
                if id~=generation or not ready then return end
                nextHook()
                later()
            end)
        end)
        if not ok then f.busy=false end
    end
    local immediate=(f.path==master or f.path==stage) and #list or math.min(#list,2)
    if immediate==2 and f.path~=cns and f.path~=cnsUI then once("binding "..f.label.." lifecycle") end
    for i=1,immediate do nextHook() end
    if immediate==2 and f.path~=cns and f.path~=cnsUI then once("bound "..f.label.." lifecycle "..success.."/2") end
    later()
end
local function requestBind(f,now)
    if f.done or f.busy then return end
    f.busy=true
    local id=generation
    if now then startFamily(f,id)
    else submit(function() startFamily(f,id) end) end
end
local function prepareCNS()
    local missing=false
    for _,path in ipairs({cns,cnsUI}) do
        local f=families[path]
        if not f.done and not f.busy then
            if valid(StaticFindObject(path)) then requestBind(f,true)
            else missing=true end
        end
    end
    return missing
end
local function prepare()
    descriptor(staticsPath)
    descriptor(meshPath)
    if descriptor(stage) then requestBind(families[stage],true) end
    for _,path in ipairs({master,workshop,store,salon}) do
        local f=families[path]
        if not f.done and valid(StaticFindObject(path)) then requestBind(f,true) end
    end
    -- BPModLoader can finish spawning CNS after ClientRestart.
    if prepareCNS() then
        local id=generation
        ExecuteWithDelay(4000,function()
            if id~=generation or not ready then return end
            submit(function()
                if id==generation and ready and prepareCNS() then once("CNS hooks incomplete; using live preview checks") end
            end)
        end)
    end
end
local function reset(on)
    generation=generation+1
    refs={}
    field,signals={},{}
    invalidate(true)
    for _,f in pairs(families) do f.busy=false end
    ready=on

    active,candidates=nil,{}
    reports,trace=0,{}
end
RegisterLoadMapPreHook(function() reset(false);log("travel: cancelled") end)
RegisterHook("/Script/Engine.PlayerController:ClientRestart",function()
    reset(true)
    safe(prepare)
end)
local function newlyCreated(w)
    if not ready or not valid(w) then return end
    local kind=name(w:GetClass())
    local family=byClass[kind]
    if not family or (family.done and not roots[kind]) then return end
    if name(w):match("^Default__") then return end

    if roots[kind] and (not active or active.key~=w:GetAddress()) then
        candidates[kind]=w:GetAddress()
    end
    requestBind(family,false)
    if not families[stage].done and not families[stage].busy and roots[kind] then
        local id=generation
        submit(function()
            if ready and id==generation and not families[stage].done and descriptor(stage) then
                requestBind(families[stage],true)
            end
        end)
    end
end
NotifyOnNewObject("/Script/SB.SBUserWidget",function(w) pcall(newlyCreated,w) end)
log("1.6.8 ready (salon outfit and accessories)")
