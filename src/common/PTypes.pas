{ PTypes - the type table of the language.

  A type is a heap record: kind, display name, and whatever the kind
  needs (array element, record fields, enum values). Types are compared
  structurally, so two `array of Integer` are the same type even if
  they were written in two places. }
unit PTypes;

{$mode delphi}{$H+}

interface

uses
  SysUtils;

type
  TTypeKind = (tnkInteger, tnkReal, tnkBoolean, tnkString, tnkArray,
    tnkRecord, tnkEnum);

  PType = ^TType;

  TType = record
    Kind: TTypeKind;
    Name: string;               // 'Integer', 'TTodo', 'array of TTodo'
    Elem: PType;                // array: element type
    FieldNames: array of string;  // record
    FieldTypes: array of PType;   // record, parallel to FieldNames
    EnumValues: array of string;  // enum: value names in order
  end;

function NewType(AKind: TTypeKind; const AName: string): PType;
function ArrayOf(Elem: PType): PType;
function FieldIndex(T: PType; const Name: string): Integer; // -1 if none
function TypesEqual(A, B: PType): Boolean;
function IsNumeric(T: PType): Boolean;
function IsComposite(T: PType): Boolean; // array or record
function IsInteger(T: PType): Boolean;

implementation

function NewType(AKind: TTypeKind; const AName: string): PType;
begin
  New(Result);
  Result.Kind := AKind;
  Result.Name := AName;
  Result.Elem := nil;
  SetLength(Result.FieldNames, 0);
  SetLength(Result.FieldTypes, 0);
  SetLength(Result.EnumValues, 0);
end;

function ArrayOf(Elem: PType): PType;
begin
  Result := NewType(tnkArray, 'array of ' + Elem.Name);
  Result.Elem := Elem;
end;

function FieldIndex(T: PType; const Name: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  if T.Kind <> tnkRecord then
    Exit;
  for I := 0 to High(T.FieldNames) do
    if SameText(T.FieldNames[I], Name) then
      Exit(I);
end;

function TypesEqual(A, B: PType): Boolean;
var
  I: Integer;
begin
  if (A = nil) or (B = nil) then
    Exit(A = B);
  if A = B then
    Exit(True);
  if A.Kind <> B.Kind then
    Exit(False);
  case A.Kind of
    tnkInteger, tnkReal, tnkBoolean, tnkString:
      Result := True;
    tnkArray:
      Result := TypesEqual(A.Elem, B.Elem);
    tnkEnum:
      Result := (Length(A.EnumValues) = Length(B.EnumValues)) and
        SameText(A.Name, B.Name);
    tnkRecord:
      begin
        Result := Length(A.FieldNames) = Length(B.FieldNames);
        if Result then
          for I := 0 to High(A.FieldNames) do
            if not SameText(A.FieldNames[I], B.FieldNames[I]) or
               not TypesEqual(A.FieldTypes[I], B.FieldTypes[I]) then
              Exit(False);
      end;
  else
    Result := False;
  end;
end;

function IsNumeric(T: PType): Boolean;
begin
  Result := (T <> nil) and (T.Kind in [tnkInteger, tnkReal]);
end;

function IsComposite(T: PType): Boolean;
begin
  Result := (T <> nil) and (T.Kind in [tnkArray, tnkRecord]);
end;

function IsInteger(T: PType): Boolean;
begin
  Result := (T <> nil) and (T.Kind = tnkInteger);
end;

end.
