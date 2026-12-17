{ view code generation: widgets, properties, events, if and
  for inside the view, and the wrapper that keeps a branch looking
  like part of its parent. }
unit PGenView;
{$mode delphi}{$H+}
interface
uses PGenCore, PGenExpr, PGenStmt, PAst, PTypes, PBuiltins, SysUtils;

function GenViewRoot(V: TNode): string;
implementation
{ ------------------------------------------------------------------ }
{ the view                                                           }

type
  TNodeList = array of TNode;

type
  TNodeList2 = array of TNode;

function KidsList(Kids: TNodeList; From: Integer; Parent: TNode): string; forward;
function GenViewItemExpr(N: TNode; Parent: TNode): string; forward;
function GenViewForSpread(N: TNode; Parent: TNode): string; forward;
function GenViewBranchExpr(B: TNode; Parent: TNode): string; forward;
function GenBranchArr(B: TNode; Parent: TNode): string; forward;

function KidsList(Kids: TNodeList; From: Integer; Parent: TNode): string;
{ The children of a view node as a JavaScript array literal. A for
  becomes a spread of the items it builds. }
var
  I: Integer;
  S: string;
begin
  S := '';
  for I := From to High(Kids) do
  begin
    if S <> '' then
      S := S + ', ';
    if Kids[I].Kind in [nkForTo, nkForIn] then
      S := S + '...' + GenViewForSpread(Kids[I], Parent)
    else
      S := S + GenViewItemExpr(Kids[I], Parent);
  end;
  Result := '[' + S + ']';
end;

function BranchWrapperKind(Parent: TNode): string;
{ A branch that holds several items stands in the place of the parent
  and keeps its direction: a wrapper inside a Row is a Row, inside a
  Column, Card or the root it is a Column. }
begin
  if (Parent <> nil) and (Parent.Kind = nkWidget) and
    SameText(Parent.Name, 'Row') then
    Result := 'Row'
  else
    Result := 'Column';
end;

function BranchWrapperProps(Parent: TNode): string;
{ The wrapper takes over the parent's spacing, align and justify, so
  its items look as if they were placed directly in the parent. }
var
  I: Integer;
  S, V: string;
  K: TNode;
begin
  S := '';
  if (Parent <> nil) and (Parent.Kind = nkWidget) then
    for I := 0 to High(Parent.Kids) do
    begin
      K := Parent.Kids[I];
      if (K.Kind = nkProp) and
        (SameText(K.Name, 'Spacing') or SameText(K.Name, 'Align') or
         SameText(K.Name, 'Justify')) then
      begin
        if S <> '' then
          S := S + ', ';
        V := GenExpr(K.Kids[0]);
        if (SameText(K.Name, 'Align') or SameText(K.Name, 'Justify')) and
          (K.Kids[0].Kind = nkIdent) then
          V := QJs(AlignJs(K.Kids[0].Name));
        S := S + LowerCase(K.Name) + ': ' + V;
      end;
    end;
  if S = '' then
    Exit('');
  Result := ', p: { ' + S + ' }';
end;

function GenPropValue(W: TWidgetInfo; P: TNode): string;
{ The value of a property. Colors, alignments and button kinds become
  their runtime form here, so the runtime stays simple. }
var
  PI: TPropInfo;
  V: TNode;
  I: Integer;
  S: string;
begin
  PI := FindProp(W.Name, P.Name);
  V := P.Kids[0];
  case PI.Kind of
    pkColor:
      if V.Kind = nkIdent then
        Result := ColorJs(V.Name)
      else if (V.Kind = nkStr) and (High(V.Kids) < 0) then
      begin
        { a '#RRGGBB' literal, its format already checked }
        S := '';
        for I := 0 to High(V.Strs) do
          S := S + V.Strs[I];
        Result := QJs(S);
      end
      else
        Result := GenExpr(V);

    pkAlign:
      if V.Kind = nkIdent then
        Result := QJs(AlignJs(V.Name))
      else
        Result := GenExpr(V);

    pkButtonKind:
      if V.Kind = nkIdent then
        Result := QJs(LowerCase(V.Name))
      else
        Result := GenExpr(V);

    pkEvent:
      if V.Kind = nkIdent then
        { OnClick := Add; the procedure itself, run on the event }
        Result := '{ f: ' + JName(V.Name) + ', a: [] }'
      else
        { OnClick := RemoveTodo(I); the arguments are evaluated now and
          captured as they are, so a procedure can act on state. }
        Result := '{ f: ' + JName(V.Name) + ', a: [' +
          GenArgs(V, True) + '] }';

  else
    Result := GenExpr(V);
  end;
end;

function GenWidgetExpr(N: TNode): string;
var
  W: TWidgetInfo;
  I, First: Integer;
  S, Props, K: string;
begin
  W := FindWidget(N.Name);
  S := '{ w: ' + QJs(W.Name);
  First := 0;
  if (High(N.Strs) >= 0) and (N.Strs[0] = 'arg') then
  begin
    if W.Arg = wakStateString then
      S := S + ', b: { g: () => ' + GenBindingGet(N.Kids[0]) +
        ', s: (v) => { ' + GenBindingSet(N.Kids[0], 'v') + ' } }'
    else
      S := S + ', t: ' + GenExpr(N.Kids[0]);
    First := 1;
  end;
  Props := '';
  for I := First to High(N.Kids) do
    if N.Kids[I].Kind = nkProp then
    begin
      if Props <> '' then
        Props := Props + ', ';
      Props := Props + LowerCase(N.Kids[I].Name) + ': ' +
        GenPropValue(W, N.Kids[I]);
    end;
  if Props <> '' then
    S := S + ', p: { ' + Props + ' }';
  K := '';
  for I := First to High(N.Kids) do
    if N.Kids[I].Kind <> nkProp then
    begin
      if K <> '' then
        K := K + ', ';
      if N.Kids[I].Kind in [nkForTo, nkForIn] then
        K := K + '...' + GenViewForSpread(N.Kids[I], N)
      else
        K := K + GenViewItemExpr(N.Kids[I], N);
    end;
  if K <> '' then
    S := S + ', k: [' + K + ']';
  Result := S + ' }';
end;

function GenViewItemExpr(N: TNode; Parent: TNode): string;
begin
  case N.Kind of
    nkWidget:
      Result := GenWidgetExpr(N);

    nkComp:
      Result := JName(N.Name) + '(' + GenArgs(N, True) + ')';

    nkIf:
      begin
        { An if in a view keeps its place in the tree; the runtime
          renders the branch that matches. }
        Result := '{ w: ''if'', c: ' + GenExpr(N.Kids[0]) +
          ', t: ' + GenViewBranchExpr(N.Kids[1], Parent);
        if High(N.Kids) >= 2 then
          Result := Result + ', f: ' + GenViewBranchExpr(N.Kids[2], Parent)
        else
          Result := Result + ', f: null';
        Result := Result + ' }';
      end;

  else
    Result := 'null'; // for-nodes are spread by their parent
  end;
end;

function GenViewBranchExpr(B: TNode; Parent: TNode): string;
{ One branch of a view if: a single node, a wrapper for several items
  that takes over the parent's spacing and direction, or null for an
  empty block. }
var
  One: TNodeList;
begin
  if B.Kind = nkBlock then
  begin
    if Length(B.Kids) = 0 then
      Exit('null');
    if (Length(B.Kids) = 1) and not
      (B.Kids[0].Kind in [nkForTo, nkForIn]) then
      Exit(GenViewItemExpr(B.Kids[0], Parent));
    Exit('{ w: ' + QJs(BranchWrapperKind(Parent)) +
      BranchWrapperProps(Parent) + ', k: ' + KidsList(B.Kids, 0, Parent) +
      ' }');
  end;
  if B.Kind in [nkForTo, nkForIn] then
  begin
    SetLength(One, 1);
    One[0] := B;
    Exit('{ w: ' + QJs(BranchWrapperKind(Parent)) +
      BranchWrapperProps(Parent) + ', k: [' + '...' +
      GenViewForSpread(B, Parent) + '] }');
  end;
  Result := GenViewItemExpr(B, Parent);
end;

function GenBranchArr(B: TNode; Parent: TNode): string;
{ The items of a for body as an array expression, so a nested for can
  be spread into it as well. }
begin
  if B.Kind = nkBlock then
    Result := KidsList(B.Kids, 0, Parent)
  else if B.Kind in [nkForTo, nkForIn] then
    Result := GenViewForSpread(B, Parent)
  else
    Result := '[' + GenViewItemExpr(B, Parent) + ']';
end;

function GenViewForSpread(N: TNode; Parent: TNode): string;
{ A for in a view builds its items when the view is built, and the
  parent spreads them into its children. }
var
  LoopVar: string;
begin
  Result := '(() => { const __out = []; ';
  if N.Kind = nkForTo then
  begin
    LoopVar := JName(N.Names[0]);
    Result := Result + 'const __from = ' + GenExpr(N.Kids[0]) + '; ';
    Result := Result + 'const __to = ' + GenExpr(N.Kids[1]) + '; ';
    if HasStep(N) then
      Result := Result + 'const __step = ' + GenExpr(N.Kids[2]) + '; '
    else
      Result := Result + 'const __step = 1; ';
    Result := Result + 'if (__step <= 0) __throw(''for step must be a ' +
      'positive Integer'', ' + IntToStr(LineOf(N)) + '); ';
    if (High(N.Strs) >= 0) and (N.Strs[0] = 'to') then
      Result := Result + 'for (let ' + LoopVar + ' = __from; ' +
        LoopVar + ' <= __to; ' + LoopVar + ' += __step) { '
    else
      Result := Result + 'for (let ' + LoopVar + ' = __from; ' +
        LoopVar + ' >= __to; ' + LoopVar + ' -= __step) { ';
  end
  else
  begin
    Result := Result + 'const __items = __copy(' + GenExpr(N.Kids[0]) +
      '); ';
    Result := Result + 'for (let __i = 0; __i < __items.length; ' +
      '__i++) { ';
    Result := Result + 'const ' + JName(N.Names[0]) + ' = __items[__i]; ';
    if N.Names[1] <> '' then
      Result := Result + 'const ' + JName(N.Names[1]) + ' = __i; ';
  end;
  Result := Result + '__out.push.apply(__out, ' +
    GenBranchArr(N.Kids[High(N.Kids)], Parent) + '); ';
  Result := Result + '} return __out; })()';
end;

function GenViewRoot(V: TNode): string;
{ Several top-level items are laid out like a Column (SPEC 6.5), so
  the root is always a Column. }
begin
  Result := '{ w: ''Column'', p: {}, k: ' + KidsList(V.Kids, 0, nil) +
    ' }';
end;

end.
