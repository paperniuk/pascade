{ PBuiltins - everything built into the language, described once, in
  tables: types, enum constants, widgets, widget properties and built-in
  routines. The parser, the checker and the code generator all read
  these tables instead of carrying their own scattered lists.

  A Find* function returns a record with an empty Name when there is no
  such entry. }
unit PBuiltins;

{$mode delphi}{$H+}

interface

uses
  SysUtils, PTypes;

type
  TStringArray = array of string;

  { --- widgets --- }
  TWidgetArgKind = (wakNone, wakString, wakStateString);
  { wakString: a String expression is the widget's main argument.
    wakStateString: Input binds to an assignable place in state. }

  TWidgetInfo = record
    Name: string;
    Arg: TWidgetArgKind;
    HasChildren: Boolean;
  end;

  { --- properties --- }
  TPropKind = (pkInt, pkColor, pkBool, pkString, pkEvent, pkAlign,
    pkButtonKind);

  TPropInfo = record
    Widget: string;   // '' means: shared by all widgets
    Name: string;
    Kind: TPropKind;
  end;

  { --- built-in routines --- }
  TBuiltinParamKind = (bkNumeric, bkInteger, bkReal, bkString, bkBoolean,
    bkArray, bkStringOrArray, bkElemOfFirst);

  TBuiltinResultKind = (brVoid, brInteger, brReal, brString, brBoolean,
    brSameAsFirst);

  TBuiltinFunc = record
    Name: string;
    IsProcedure: Boolean;
    Params: array of TBuiltinParamKind;
    ResultKind: TBuiltinResultKind;
  end;

  { --- enum constants --- }
  TEnumConstInfo = record
    Name: string;
    TypeName: string;      // 'TColor', 'TAlign', 'TButtonKind'
    OnlyForProp: string;   // '' = everywhere; otherwise the one property
                           // this constant may be used with
  end;

var
  TyInteger, TyReal, TyBoolean, TyString: PType;
  TyColor, TyAlign, TyButtonKind: PType;

procedure InitBuiltins;

function BuiltinType(const AName: string): PType; // nil if none

function FindWidget(const AName: string): TWidgetInfo;
function WidgetNames: TStringArray;

function FindProp(const AWidget, AName: string): TPropInfo;
function WidgetPropNames(const AWidget: string): TStringArray;

function FindBuiltinFunc(const AName: string): TBuiltinFunc;
function BuiltinFuncNames: TStringArray;

function FindEnumConst(const AName: string): TEnumConstInfo;
function EnumConstNames: TStringArray;

function ProtectedNames: TStringArray;
{ Names the user may not redefine: routines, constants, types, widgets. }

implementation

var
  Widgets: array of TWidgetInfo;
  Props: array of TPropInfo;
  Funcs: array of TBuiltinFunc;
  EnumConsts: array of TEnumConstInfo;

procedure AddWidget(const N: string; Arg: TWidgetArgKind; Kids: Boolean);
begin
  SetLength(Widgets, Length(Widgets) + 1);
  Widgets[High(Widgets)].Name := N;
  Widgets[High(Widgets)].Arg := Arg;
  Widgets[High(Widgets)].HasChildren := Kids;
end;

procedure AddProp(const Widget, N: string; K: TPropKind);
begin
  SetLength(Props, Length(Props) + 1);
  Props[High(Props)].Widget := Widget;
  Props[High(Props)].Name := N;
  Props[High(Props)].Kind := K;
end;

procedure AddFunc(const N: string; IsProc: Boolean;
  const ParamKinds: array of TBuiltinParamKind; RK: TBuiltinResultKind);
var
  I: Integer;
begin
  SetLength(Funcs, Length(Funcs) + 1);
  with Funcs[High(Funcs)] do
  begin
    Name := N;
    IsProcedure := IsProc;
    SetLength(Params, Length(ParamKinds));
    for I := 0 to High(ParamKinds) do
      Params[I] := ParamKinds[I];
    ResultKind := RK;
  end;
end;

procedure AddEnumConst(const N, TypeName, OnlyFor: string);
begin
  SetLength(EnumConsts, Length(EnumConsts) + 1);
  EnumConsts[High(EnumConsts)].Name := N;
  EnumConsts[High(EnumConsts)].TypeName := TypeName;
  EnumConsts[High(EnumConsts)].OnlyForProp := OnlyFor;
end;

procedure SetEnumValues(T: PType; const V: array of string);
var
  I: Integer;
begin
  SetLength(T.EnumValues, Length(V));
  for I := 0 to High(V) do
    T.EnumValues[I] := V[I];
end;

procedure InitBuiltins;
begin
  if TyInteger <> nil then
    Exit; // already initialized

  { --- basic types --- }
  TyInteger := NewType(tnkInteger, 'Integer');
  TyReal := NewType(tnkReal, 'Real');
  TyBoolean := NewType(tnkBoolean, 'Boolean');
  TyString := NewType(tnkString, 'String');

  { --- built-in enumerations --- }
  TyColor := NewType(tnkEnum, 'TColor');
  SetEnumValues(TyColor, ['Black', 'White', 'Gray', 'LightGray', 'Red',
    'Green', 'Blue', 'Orange', 'Yellow', 'Purple', 'Pink', 'Teal']);

  TyAlign := NewType(tnkEnum, 'TAlign');
  SetEnumValues(TyAlign, ['AtStart', 'Centered', 'AtEnd', 'Stretched',
    'SpaceBetween']);

  TyButtonKind := NewType(tnkEnum, 'TButtonKind');
  SetEnumValues(TyButtonKind, ['Primary', 'Secondary', 'Danger']);

  { --- enum constants --- }
  AddEnumConst('Black', 'TColor', '');
  AddEnumConst('White', 'TColor', '');
  AddEnumConst('Gray', 'TColor', '');
  AddEnumConst('LightGray', 'TColor', '');
  AddEnumConst('Red', 'TColor', '');
  AddEnumConst('Green', 'TColor', '');
  AddEnumConst('Blue', 'TColor', '');
  AddEnumConst('Orange', 'TColor', '');
  AddEnumConst('Yellow', 'TColor', '');
  AddEnumConst('Purple', 'TColor', '');
  AddEnumConst('Pink', 'TColor', '');
  AddEnumConst('Teal', 'TColor', '');

  AddEnumConst('AtStart', 'TAlign', '');
  AddEnumConst('Centered', 'TAlign', '');
  AddEnumConst('AtEnd', 'TAlign', '');
  AddEnumConst('Stretched', 'TAlign', 'Align');
  AddEnumConst('SpaceBetween', 'TAlign', 'Justify');

  AddEnumConst('Primary', 'TButtonKind', '');
  AddEnumConst('Secondary', 'TButtonKind', '');
  AddEnumConst('Danger', 'TButtonKind', '');

  { --- widgets: name, main argument, children --- }
  AddWidget('Column', wakNone, True);
  AddWidget('Row', wakNone, True);
  AddWidget('Card', wakNone, True);
  AddWidget('Text', wakString, False);
  AddWidget('Button', wakString, False);
  AddWidget('Input', wakStateString, False);
  AddWidget('Checkbox', wakString, False);
  AddWidget('Image', wakString, False);
  AddWidget('Divider', wakNone, False);
  AddWidget('Spacer', wakNone, False);

  { --- properties shared by all widgets (Widget = '') --- }
  AddProp('', 'Padding', pkInt);
  AddProp('', 'Width', pkInt);
  AddProp('', 'Height', pkInt);
  AddProp('', 'Radius', pkInt);
  AddProp('', 'Color', pkColor);
  AddProp('', 'Background', pkColor);
  AddProp('', 'Expand', pkBool);

  { --- widget-specific properties --- }
  AddProp('Column', 'Spacing', pkInt);
  AddProp('Column', 'Align', pkAlign);
  AddProp('Column', 'Justify', pkAlign);
  AddProp('Row', 'Spacing', pkInt);
  AddProp('Row', 'Align', pkAlign);
  AddProp('Row', 'Justify', pkAlign);
  AddProp('Card', 'Spacing', pkInt);
  AddProp('Text', 'Size', pkInt);
  AddProp('Text', 'Bold', pkBool);
  AddProp('Text', 'Italic', pkBool);
  AddProp('Text', 'Strike', pkBool);
  AddProp('Button', 'Kind', pkButtonKind);
  AddProp('Button', 'Enabled', pkBool);
  AddProp('Button', 'OnClick', pkEvent);
  AddProp('Input', 'Placeholder', pkString);
  AddProp('Input', 'OnEnter', pkEvent);
  AddProp('Checkbox', 'Checked', pkBool);
  AddProp('Checkbox', 'OnChange', pkEvent);

  { --- built-in routines --- }
  AddFunc('Length', False, [bkStringOrArray], brInteger);
  AddFunc('Upper', False, [bkString], brString);
  AddFunc('Lower', False, [bkString], brString);
  AddFunc('Trim', False, [bkString], brString);
  AddFunc('Copy', False, [bkString, bkInteger, bkInteger], brString);
  AddFunc('Pos', False, [bkString, bkString], brInteger);
  AddFunc('StrToIntDef', False, [bkString, bkInteger], brInteger);
  AddFunc('StrToFloatDef', False, [bkString, bkReal], brReal);
  AddFunc('Round', False, [bkNumeric], brInteger);
  AddFunc('Trunc', False, [bkNumeric], brInteger);
  AddFunc('Abs', False, [bkNumeric], brSameAsFirst);
  AddFunc('Min', False, [bkNumeric, bkNumeric], brSameAsFirst);
  AddFunc('Max', False, [bkNumeric, bkNumeric], brSameAsFirst);
  AddFunc('Sqrt', False, [bkNumeric], brReal);
  AddFunc('Append', True, [bkArray, bkElemOfFirst], brVoid);
  AddFunc('Remove', True, [bkArray, bkInteger], brVoid);
  AddFunc('Clear', True, [bkArray], brVoid);
end;

function BuiltinType(const AName: string): PType;
begin
  if SameText(AName, 'Integer') then
    Result := TyInteger
  else if SameText(AName, 'Real') then
    Result := TyReal
  else if SameText(AName, 'Boolean') then
    Result := TyBoolean
  else if SameText(AName, 'String') then
    Result := TyString
  else if SameText(AName, 'TColor') then
    Result := TyColor
  else if SameText(AName, 'TAlign') then
    Result := TyAlign
  else if SameText(AName, 'TButtonKind') then
    Result := TyButtonKind
  else
    Result := nil;
end;

function FindWidget(const AName: string): TWidgetInfo;
var
  I: Integer;
begin
  Result.Name := '';
  for I := 0 to High(Widgets) do
    if SameText(Widgets[I].Name, AName) then
      Exit(Widgets[I]);
end;

function WidgetNames: TStringArray;
var
  I: Integer;
begin
  SetLength(Result, Length(Widgets));
  for I := 0 to High(Widgets) do
    Result[I] := Widgets[I].Name;
end;

function FindProp(const AWidget, AName: string): TPropInfo;
var
  I: Integer;
begin
  Result.Name := '';
  for I := 0 to High(Props) do
    if SameText(Props[I].Name, AName) and
       (SameText(Props[I].Widget, AWidget) or (Props[I].Widget = '')) then
      Exit(Props[I]);
end;

function WidgetPropNames(const AWidget: string): TStringArray;
var
  I, N: Integer;
begin
  N := 0;
  for I := 0 to High(Props) do
    if (Props[I].Widget = '') or SameText(Props[I].Widget, AWidget) then
      Inc(N);
  SetLength(Result, N);
  N := 0;
  for I := 0 to High(Props) do
    if (Props[I].Widget = '') or SameText(Props[I].Widget, AWidget) then
    begin
      Result[N] := Props[I].Name;
      Inc(N);
    end;
end;

function FindBuiltinFunc(const AName: string): TBuiltinFunc;
var
  I: Integer;
begin
  Result.Name := '';
  for I := 0 to High(Funcs) do
    if SameText(Funcs[I].Name, AName) then
      Exit(Funcs[I]);
end;

function BuiltinFuncNames: TStringArray;
var
  I: Integer;
begin
  SetLength(Result, Length(Funcs));
  for I := 0 to High(Funcs) do
    Result[I] := Funcs[I].Name;
end;

function FindEnumConst(const AName: string): TEnumConstInfo;
var
  I: Integer;
begin
  Result.Name := '';
  for I := 0 to High(EnumConsts) do
    if SameText(EnumConsts[I].Name, AName) then
      Exit(EnumConsts[I]);
end;

function EnumConstNames: TStringArray;
var
  I: Integer;
begin
  SetLength(Result, Length(EnumConsts));
  for I := 0 to High(EnumConsts) do
    Result[I] := EnumConsts[I].Name;
end;

function ProtectedNames: TStringArray;
var
  I, N: Integer;
  TypeNames: array[0..6] of string;
begin
  TypeNames[0] := 'Integer';
  TypeNames[1] := 'Real';
  TypeNames[2] := 'Boolean';
  TypeNames[3] := 'String';
  TypeNames[4] := 'TColor';
  TypeNames[5] := 'TAlign';
  TypeNames[6] := 'TButtonKind';
  SetLength(Result, Length(Widgets) + Length(Funcs) +
    Length(EnumConsts) + Length(TypeNames));
  N := 0;
  for I := 0 to High(Widgets) do
  begin
    Result[N] := Widgets[I].Name;
    Inc(N);
  end;
  for I := 0 to High(Funcs) do
  begin
    Result[N] := Funcs[I].Name;
    Inc(N);
  end;
  for I := 0 to High(EnumConsts) do
  begin
    Result[N] := EnumConsts[I].Name;
    Inc(N);
  end;
  for I := 0 to High(TypeNames) do
  begin
    Result[N] := TypeNames[I];
    Inc(N);
  end;
end;

end.
