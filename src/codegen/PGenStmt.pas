{ statement code generation: blocks, assignments, calls,
  print, if/while/repeat, both for forms, break/continue/exit and
  inline variables. }
unit PGenStmt;
{$mode delphi}{$H+}
interface
uses PGenCore, PGenExpr, PAst, PTypes, SysUtils;

procedure GenStmt(N: TNode);
procedure GenBlockKids(B: TNode);
procedure GenLocalDecl(D: TNode);
function HasStep(N: TNode): Boolean;
implementation
{ ------------------------------------------------------------------ }
{ statements                                                          }


procedure GenBlockKids(B: TNode);
var
  I: Integer;
begin
  Indent;
  for I := 0 to High(B.Kids) do
    GenStmt(B.Kids[I]);
  Unindent;
end;

procedure GenBody(B: TNode);
{ One statement as a body: a block keeps its own braces, anything
  else is emitted directly, so the output stays tight. }
begin
  if B.Kind = nkBlock then
    GenBlockKids(B)
  else
    GenStmt(B);
end;

procedure GenLocalDecl(D: TNode);
var
  I: Integer;
  S: string;
begin
  for I := 0 to High(D.Names) do
  begin
    S := JName(D.Names[I]);
    if D.Kids[1] <> nil then
      Emit('let ' + S + ' = ' + GenValue(D.Kids[1]) + ';')
    else
      Emit('let ' + S + ' = ' + GenDefault(D.Ty) + ';');
  end;
end;

function HasStep(N: TNode): Boolean;
begin
  Result := (High(N.Strs) >= 1) and (N.Strs[1] = 'step');
end;

procedure GenForHeadCommon(N: TNode; const VarName: string);
{ Emits the __from/__to/__step temporaries of a numeric for and the
  runtime check of the step. }
begin
  Emit('const __from = ' + GenExpr(N.Kids[0]) + ';');
  Emit('const __to = ' + GenExpr(N.Kids[1]) + ';');
  if HasStep(N) then
    Emit('const __step = ' + GenExpr(N.Kids[2]) + ';')
  else
    Emit('const __step = 1;');
  Emit('if (__step <= 0) __throw(''for step must be a positive Integer'', ' +
    IntToStr(LineOf(N)) + ');');
end;

procedure GenStmt(N: TNode);
var
  I: Integer;
  L: TNode;
  VS, S: string;
  LoopVar: string;
begin
  case N.Kind of
    nkBlock:
      begin
        Emit('{');
        GenBlockKids(N);
        Emit('}');
      end;

    nkAssign:
      begin
        L := N.Kids[0];
        VS := GenValue(N.Kids[1]);
        if L.Kind = nkIndex then
          Emit('__aset(' + GenExpr(L.Kids[0]) + ', ' +
            GenExpr(L.Kids[1]) + ', ' + VS + ', ' +
            IntToStr(LineOf(L)) + ');')
        else
          Emit(GenSetTarget(L) + ' = ' + VS + ';');
      end;

    nkCall:
      Emit(GenExpr(N) + ';');

    nkPrint:
      begin
        S := '';
        for I := 0 to High(N.Kids) do
        begin
          if I > 0 then
            S := S + ', ';
          S := S + GenExpr(N.Kids[I]);
        end;
        Emit('__print([' + S + ']);');
      end;

    nkIf:
      begin
        Emit('if (' + GenExpr(N.Kids[0]) + ') {');
        GenBody(N.Kids[1]);
        Emit('}');
        if High(N.Kids) >= 2 then
        begin
          Emit(' else {');
          GenBody(N.Kids[2]);
          Emit('}');
        end;
      end;

    nkWhile:
      begin
        Emit('while (' + GenExpr(N.Kids[0]) + ') {');
        GenBody(N.Kids[1]);
        Emit('}');
      end;

    nkRepeat:
      begin
        Emit('do {');
        GenBody(N.Kids[0]);
        Emit('} while (!(' + GenExpr(N.Kids[1]) + '));');
      end;

    nkForTo:
      begin
        Emit('{');
        Indent;
        GenForHeadCommon(N, JName(N.Names[0]));
        LoopVar := JName(N.Names[0]);
        if (High(N.Strs) >= 0) and (N.Strs[0] = 'to') then
          Emit('for (let ' + LoopVar + ' = __from; ' + LoopVar +
            ' <= __to; ' + LoopVar + ' += __step) {')
        else
          Emit('for (let ' + LoopVar + ' = __from; ' + LoopVar +
            ' >= __to; ' + LoopVar + ' -= __step) {');
        Indent;
        GenBody(N.Kids[High(N.Kids)]);
        Unindent;
        Emit('}');
        Unindent;
        Emit('}');
      end;

    nkForIn:
      begin
        Emit('{');
        Indent;
        { the loop runs over a copy of the array }
        Emit('const __items = __copy(' + GenExpr(N.Kids[0]) + ');');
        Emit('for (let __i = 0; __i < __items.length; __i++) {');
        Indent;
        Emit('const ' + JName(N.Names[0]) + ' = __items[__i];');
        if N.Names[1] <> '' then
          Emit('const ' + JName(N.Names[1]) + ' = __i;');
        GenBody(N.Kids[1]);
        Unindent;
        Emit('}');
        Unindent;
        Emit('}');
      end;

    nkBreak:
      Emit('break;');

    nkContinue:
      Emit('continue;');

    nkExit:
      if High(N.Kids) >= 0 then
        Emit('return ' + GenValue(N.Kids[0]) + ';')
      else
        Emit('return;');

    nkInlineVar:
      begin
        S := JName(N.Name);
        if N.Kids[1] <> nil then
          Emit('let ' + S + ' = ' + GenValue(N.Kids[1]) + ';')
        else
          Emit('let ' + S + ' = ' + GenDefault(N.Ty) + ';');
      end;

  else
    Emit('; // unsupported statement');
  end;
end;

end.
