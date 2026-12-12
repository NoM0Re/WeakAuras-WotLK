if not WeakAuras.IsLibsOK() then return end
---@type string
local AddonName = ...
---@class OptionsPrivate
local OptionsPrivate = select(2, ...)

-- WoW APIs
local CreateFrame = CreateFrame

local AceGUI = LibStub("AceGUI-3.0")

---@class WeakAuras
local WeakAuras = WeakAuras
local L = WeakAuras.L

local importexport

local function ConstructImportExport(frame)
  local group = AceGUI:Create("WeakAurasInlineGroup");
  group.frame:SetParent(frame);
  group.frame:SetFrameLevel(frame:GetFrameLevel() + 1)
  group.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -63);
  group.frame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 46);
  group.frame:Hide();
  group:PauseLayout()

  local importInput = AceGUI:Create("MultiLineEditBox")
  importInput:DisableButton(true)
  importInput:SetParent(group)
  importInput.frame:SetAllPoints(group.content)
  importInput.editBox:SetScript("OnEscapePressed", function() group:Close() end)

  local exportInput = AceGUI:Create("MultiLineEditBox")
  exportInput:DisableButton(true)
  exportInput:SetParent(group)
  exportInput.frame:SetAllPoints(group.content)
  exportInput.editBox:SetScript("OnEscapePressed", function() group:Close() end)

  local close = CreateFrame("Button", nil, group.frame, "UIPanelButtonTemplate");
  close:SetScript("OnClick", function() group:Close() end);
  close:SetPoint("BOTTOMRIGHT", -20, -24);
  close:SetFrameLevel(group.frame:GetFrameLevel() + 2)
  close:SetHeight(20);
  close:SetWidth(100);
  close:SetText(L["Close"])

  local displayStr
  function group.Open(self, mode, id)
    if(frame.window == "texture") then
      local texturepicker = OptionsPrivate.TexturePicker(frame, true)
      if texturepicker then
        texturepicker:CancelClose();
      end
    elseif(frame.window == "icon") then
      local iconpicker = OptionsPrivate.IconPicker(frame, true)
      if iconpicker then
        iconpicker:CancelClose();
      end
    elseif(frame.window == "model") then
      local modelpicker = OptionsPrivate.ModelPicker(frame, true)
      if modelpicker then
        modelpicker:CancelClose();
      end
    end
    frame.window = "importexport";
    frame:UpdateFrameVisible()
    if(mode == "export" or mode == "table") then
      OptionsPrivate.SetTitle(L["Exporting"])
      importInput.frame:Hide()
      exportInput.frame:Show()
      if(id) then
        if(mode == "export") then
          displayStr = OptionsPrivate.Private.DisplayToString(id, true);
        elseif(mode == "table") then
          displayStr = OptionsPrivate.Private.DataToString(id, true);
        end
        exportInput.editBox:SetScript("OnTextChanged", function(self)
          if displayStr then
            self:SetText(displayStr);
            self:HighlightText();
          end
        end);
        exportInput.editBox:SetScript("OnMouseUp", function(self)
          self:HighlightText();
        end);
        exportInput:SetLabel(id.." - "..#displayStr);
        exportInput:SetText(displayStr);
        exportInput.editBox:HighlightText();
        exportInput:SetFocus();
      end
    elseif(mode == "import") then
      OptionsPrivate.SetTitle(L["Importing"])
      exportInput.frame:Hide()
      importInput.frame:Show()

      local chunks, chars = {}, 0
      importInput.editBox:SetScript("OnChar", function(self)
        chars = chars + 1
        if chars == 128 then
          local cursor = self:GetCursorPosition()
          chunks[#chunks + 1] = self:GetText():sub(1, cursor)
          self:HighlightText(0, cursor)
          chars = 0
        end
      end)
      importInput.editBox:SetScript("OnTextChanged", function(self)
        local pasted = self:GetText()
        if #chunks > 0 then
          if chars == 0 then
            chunks[#chunks] = nil
          end
          chunks[#chunks + 1] = pasted
          pasted = table.concat(chunks)
          chunks = {}
          self:HighlightText()
        end
        chars = 0
        pasted = pasted:match("^%s*(.-)%s*$")
        if #pasted > 20 then
          WeakAuras.Import(pasted)
        end
      end)
      importInput.editBox:SetText("");
      importInput:SetLabel(L["Paste text below"]);
      importInput:SetFocus();
    end
  end

  function group.Close()
    importInput:ClearFocus()
    exportInput:ClearFocus()
    displayStr = nil
    importInput:SetText("")
    exportInput:SetText("")
    frame.window = "default";
    frame:UpdateFrameVisible()
  end

  return group
end

function OptionsPrivate.ImportExport(frame, noConstruct)
  importexport = importexport or (not noConstruct and ConstructImportExport(frame))
  return importexport
end
