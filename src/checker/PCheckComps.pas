{ component recursion: the call graph of the components
  and the search for a cycle. }
unit PCheckComps;
{$mode delphi}{$H+}
interface
uses PCheckCore, PAst, SysUtils;

procedure CheckComponentCycles;

implementation
{ ------------------------------------------------------------------ }
{ component recursion                                                 }

procedure CollectCompCalls(V: TNode; var Calls: TNodeList);
var
  I: Integer;
begin
  if V = nil then
    Exit;
  case V.Kind of
    nkComp:
      begin
        SetLength(Calls, Length(Calls) + 1);
        Calls[High(Calls)] := V;
      end;
    nkWidget:
      for I := 0 to High(V.Kids) do
        if V.Kids[I].Kind <> nkProp then
          CollectCompCalls(V.Kids[I], Calls);
    nkIf:
      for I := 1 to High(V.Kids) do
        CollectCompCalls(V.Kids[I], Calls);
    nkForTo, nkForIn:
      CollectCompCalls(V.Kids[High(V.Kids)], Calls);
    nkBlock:
      for I := 0 to High(V.Kids) do
        CollectCompCalls(V.Kids[I], Calls);
  end;
end;

function FindCompByName(const Name: string; out Node: TNode): Boolean;
var
  I: Integer;
begin
  Node := nil;
  Result := False;
  for I := 0 to High(FCompNodes) do
    if SameText(FCompNodes[I].Name, Name) then
    begin
      Node := FCompNodes[I];
      Exit(True);
    end;
end;

procedure CheckComponentCycles;
{ A depth-first search over the component call graph. Gray means "on
  the current path": meeting a gray component is a cycle. }

  procedure Visit(Node: TNode);
  var
    I: Integer;
    Calls: TNodeList;
    Other: TNode;
    Idx: Integer;
  begin
    Idx := -1;
    for I := 0 to High(FCompNodes) do
      if FCompNodes[I] = Node then
        Idx := I;
    if Idx < 0 then
      Exit;
    if FCompState[Idx] = 1 then
    begin
      ErrAtHint(Node, 'recursive component ''' + Node.Name +
        ''' is not allowed',
        'a component may not call itself, directly or through another');
      Exit;
    end;
    if FCompState[Idx] = 2 then
      Exit;
    FCompState[Idx] := 1;
    for I := 0 to High(Node.Kids) do
      if Node.Kids[I].Kind = nkView then
        CollectCompCalls(Node.Kids[I], Calls);
    for I := 0 to High(Calls) do
      if FindCompByName(Calls[I].Name, Other) then
        Visit(Other);
    FCompState[Idx] := 2;
  end;

var
  I: Integer;
begin
  for I := 0 to High(FCompNodes) do
    Visit(FCompNodes[I]);
end;
end.
