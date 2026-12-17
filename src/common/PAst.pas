{ PAst - the nodes of the syntax tree.

  Every node knows its kind, where it came from in the source (byte
  offset and length, so diagnostics can underline it), and whatever
  payload its kind needs. After type checking, expressions also carry
  their type in Ty.

  The tree is printed with indentation by the "ast" command. }
unit PAst;

{$mode delphi}{$H+}

interface

uses
  SysUtils, PTypes, PSource;

type
  TNodeKind = (
    { program structure }
    nkProgram, nkTypeDecl, nkField, nkDecl, nkConstDecl, nkRoutine,
    nkParam, nkLocalVars, nkComponent, nkTypeRef, nkBlock,
    { statements }
    nkAssign, nkCall, nkPrint, nkIf, nkWhile, nkRepeat, nkForTo,
    nkForIn, nkBreak, nkContinue, nkExit, nkInlineVar,
    { expressions }
    nkInt, nkReal, nkStr, nkBool, nkIdent, nkArrayLit, nkBin, nkNot,
    nkNeg, nkChain, nkIfExpr, nkIndex, nkFieldAcc, nkRecordInit,
    { view }
    nkView, nkWidget, nkProp, nkComp);

  TNode = class
  public
    Kind: TNodeKind;
    Offset: Integer;           // 0-based byte offset in the source
    Len: Integer;              // byte length, for the caret underline
    Name: string;              // identifier, operator, widget, literal text
    IntVal: Int64;
    RealVal: Double;
    Names: array of string;    // declared names, record fields, loop vars
    Strs: array of string;     // misc: direction, string parts
    Kids: array of TNode;
    Ty: PType;                 // set by the checker for expressions
    ResTy: PType;              // nkTypeRef: the resolved type, cached
    IsFunction: Boolean;
    RetTypeRef: TNode;         // nkRoutine only: the return type node
    constructor Create(AKind: TNodeKind; AOffset: Integer; ALen: Integer);
  end;

function NodeKindName(K: TNodeKind): string;
function JoinNames(const V: array of string): string;

procedure PrintNode(N: TNode; Indent: Integer; var Out: string);
{ Appends the indented tree of N to Out. }

implementation

constructor TNode.Create(AKind: TNodeKind; AOffset, ALen: Integer);
begin
  inherited Create;
  Kind := AKind;
  Offset := AOffset;
  Len := ALen;
  Name := '';
  IntVal := 0;
  RealVal := 0;
  IsFunction := False;
end;

function NodeKindName(K: TNodeKind): string;
const
  Names: array[TNodeKind] of string = (
    'Program', 'TypeDecl', 'Field', 'Decl', 'ConstDecl', 'Routine',
    'Param', 'LocalVars', 'Component', 'TypeRef', 'Block',
    'Assign', 'Call', 'Print', 'If', 'While', 'Repeat', 'ForTo',
    'ForIn', 'Break', 'Continue', 'Exit', 'InlineVar',
    'Int', 'Real', 'String', 'Bool', 'Ident', 'ArrayLit', 'Bin',
    'Not', 'Neg', 'Chain', 'IfExpr', 'Index', 'FieldAccess',
    'RecordInit',
    'View', 'Widget', 'Prop', 'Comp');
begin
  Result := Names[K];
end;

function JoinNames(const V: array of string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(V) do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + V[I];
  end;
end;

procedure Append(var Out: string; const S: string);
begin
  Out := Out + S + #10;
end;

procedure PrintNode(N: TNode; Indent: Integer; var Out: string);
var
  I: Integer;
  Line, Col: Integer;
  Head, Dir: string;
begin
  if N = nil then
    Exit;
  Line := Src.LineOf(N.Offset);
  Col := Src.ColOf(N.Offset);
  Head := NodeKindName(N.Kind) + Format(' (%d:%d)', [Line, Col]);
  case N.Kind of
    nkInt:
      Head := Head + ' = ' + IntToStr(N.IntVal);
    nkReal:
      Head := Head + ' = ' + FloatToStr(N.RealVal);
    nkStr:
      Head := Head + ' = ''' + JoinNames(N.Strs) + '''';
    nkBin, nkChain:
      Head := Head + ' op=' + N.Name;
    nkForTo:
      begin
        Dir := N.Strs[0];
        if Dir = '' then
          Dir := 'to';
        Head := Head + ' ' + Dir + ' ' + N.Names[0];
      end;
    nkForIn:
      begin
        Head := Head + ' item=' + N.Names[0];
        if High(N.Names) >= 1 then
          if N.Names[1] <> '' then
            Head := Head + ' index=' + N.Names[1];
      end;
    nkDecl, nkField, nkParam:
      Head := Head + ' ' + JoinNames(N.Names);
    nkRoutine:
      if N.IsFunction then
        Head := Head + ' (function)'
      else
        Head := Head + ' (procedure)';
  else
    if N.Name <> '' then
      Head := Head + ' ' + N.Name;
    if N.Ty <> nil then
      Head := Head + ' : ' + N.Ty.Name;
  end;
  Append(Out, StringOfChar(' ', Indent) + Head);

  for I := 0 to High(N.Kids) do
    PrintNode(N.Kids[I], Indent + 2, Out);
end;

end.
