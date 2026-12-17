{ ParseView.inc - part of unit PParser (src/parser).
  Included by PParser.pas. Holds the view bodies only;
  no unit header and no uses of its own. }
{ view                                                                }

function TPParser.ParseView: TNode;
var
  T: TToken;
  V: TNode;
begin
  T := Expect(tkView, '''view''');
  PushOpen('view', T.Offset);
  V := TNode.Create(nkView, T.Offset, T.Len);
  while not Check(tkEnd) do
    V.Kids += [ParseViewItem];
  ExpectEnd;
  Result := V;
end;

function TPParser.ParseViewItemInner: TNode;
var
  T: TToken;
  N: TNode;
begin
  T := CurTok;
  case T.Kind of
    tkIf:
      begin
        Advance;
        N := TNode.Create(nkIf, T.Offset, T.Len);
        N.Kids += [ParseExpr];
        Expect(tkThen, '''then''');
        N.Kids += [ParseViewBranch];
        if Check(tkElse) then
        begin
          Advance;
          N.Kids += [ParseViewBranch];
        end;
        Result := N;
      end;

    tkFor:
      begin
        N := ParseForHead;
        N.Kids += [ParseViewBranch];
        Result := N;
      end;

    tkIdent:
      Result := ParseWidget;

  else
    Die('expected a widget, a component, ''if'' or ''for'' in the view ' +
      'but found ' + TokDesc(CurTok), '', CurTok.Offset, CurTok.Len);
    Result := nil; // unreachable
  end;
end;

function TPParser.ParseViewBranch: TNode;
var
  T: TToken;
  B: TNode;
begin
  if Check(tkBegin) then
  begin
    T := CurTok;
    Advance;
    PushOpen('block in the view', T.Offset);
    B := TNode.Create(nkBlock, T.Offset, T.Len);
    while not Check(tkEnd) do
      case CurTok.Kind of
        tkIf, tkFor, tkIdent:
          B.Kids += [ParseViewItem];
      else
        Die('expected a widget, ''if'' or ''for'' in the view block but ' +
          'found ' + TokDesc(CurTok), '', CurTok.Offset, CurTok.Len);
      end;
    ExpectEnd;
    Accept(tkSemi); // the semicolon after the block is optional
    Result := B;
  end
  else
    Result := ParseViewItem;
end;

function TPParser.ParseWidget: TNode;
var
  T, P, NameTok: TToken;
  W: TWidgetInfo;
  N, E: TNode;
  InProps: Boolean;
  S: string;
begin
  T := CurTok;
  W := FindWidget(T.Name);

  { A name missing from the widget table is a component. Components are
    called like Comp(A, B); or Comp; - they have no block. Anything
    else after such a name is the typo the spec asks us to catch. }
  if W.Name = '' then
  begin
    N := TNode.Create(nkComp, T.Offset, T.Len);
    N.Name := T.Name;
    Advance; // the component name
    if Check(tkLParen) then
    begin
      N.Strs += ['call'];
      Advance;
      if not Check(tkRParen) then
        repeat
          N.Kids += [ParseExpr];
        until not Accept(tkComma);
      Expect(tkRParen, ') after the component arguments');
      Expect(tkSemi, '; after the component call');
    end
    else if Check(tkSemi) then
    begin
      N.Strs += ['bare'];
      Advance;
    end
    else
    begin
      { A name missing from the widget table is a component, and a
        component is called only as Comp(A, B); or Comp;. Anything else
        after the name is the typo the spec asks us to catch. }
      S := DidYouMean(T.Name, WidgetNames);
      if S = '' then
        Die('unknown widget ''' + T.Name + '''',
          'check the name of the widget or the component', T.Offset, T.Len)
      else
        Die('unknown widget ''' + T.Name + '''',
          'did you mean ''' + S + '''?', T.Offset, T.Len);
      Result := nil; // unreachable
    end;
    Result := N;
    Exit;
  end;

  Advance; // widget name
  N := TNode.Create(nkWidget, T.Offset, T.Len);
  N.Name := W.Name;

  { main argument, if the widget has one }
  if W.Arg <> wakNone then
  begin
    if (CurTok.Kind = tkIdent) and (PeekTok(1).Kind = tkAssign) then
      Die('widget ''' + W.Name + ''' needs a text argument',
        'write ' + W.Name + ' ''...' + ''' first', T.Offset, T.Len)
    else if not ExprStarts(CurTok.Kind) then
      Die('widget ''' + W.Name + ''' needs a text argument but found ' +
        TokDesc(CurTok), '', CurTok.Offset, CurTok.Len);
    N.Strs += ['arg'];
    N.Kids += [ParseExpr];
  end;

  if Check(tkSemi) then
  begin
    Advance; // a widget without a block: Divider; or Text 'Hi';
    Result := N;
    Exit;
  end;

  { block widget: properties first, then child items, then end ; }
  PushOpen('widget ''' + W.Name + '''', T.Offset);
  InProps := True;
  while not Check(tkEnd) do
    if Check(tkIdent) and (PeekTok(1).Kind = tkAssign) then
    begin
      P := CurTok;
      if not InProps then
        Die('properties must come before child widgets',
          'move ''' + P.Name + ''' up, next to the other properties',
          P.Offset, P.Len);
      Advance; // property name
      Advance; // :=
      E := TNode.Create(nkProp, P.Offset, P.Len);
      E.Name := P.Name;
      E.Kids += [ParseExpr];
      Expect(tkSemi, ''';'' after the property value');
      N.Kids += [E];
    end
    else
    begin
      InProps := False;
      case CurTok.Kind of
        tkIf, tkFor, tkIdent:
          N.Kids += [ParseViewItem];
      else
        Die('expected a property or a child widget but found ' +
          TokDesc(CurTok), '', CurTok.Offset, CurTok.Len);
      end;
    end;
  ExpectEnd;
  if Check(tkSemi) then
    Advance
  else
  begin
    T := CurTok;
    if CanStartViewItem(T.Kind) then
      Die('expected '';'' after the widget ''end'' but found ' +
        TokDesc(T), 'a widget block is terminated by ''end;''',
        T.Offset, T.Len)
    else if Length(FOpen) > 0 then
      { the token cannot continue anything: an enclosing block - most
        often the view - is missing its 'end' }
      Die('expected ''end'' to close ' + FOpen[High(FOpen)].Desc +
        ' (started at line ' +
        IntToStr(Src.LineOf(FOpen[High(FOpen)].Offset)) +
        ') but found ' + TokDesc(T), '', T.Offset, T.Len)
    else
      Die('expected '';'' after the widget ''end'' but found ' +
        TokDesc(T), '', T.Offset, T.Len);
  end;
  Result := N;
end;

{ ------------------------------------------------------------------ }

