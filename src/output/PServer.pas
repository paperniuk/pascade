{ PServer - the serve command: a small HTTP server with live reload.

  Built on the fphttpserver unit that ships with FPC (Threaded := True,
  cthreads first in the main program). Endpoints:

    GET /            the compiled page (mode: serve)
    GET /__version   a small JSON object with the file version and,
                     when the file does not compile, the diagnostic;
                     the page polls it every 500 ms; when the version
                     changes the page saves its state and reloads; when
                     there is a compile error the same diagnostic as in
                     the terminal is shown over the page

  The file is watched from the main thread, so recompilation never
  happens inside a request thread. Page, error and version are
  published through two slots and an index that is flipped after the
  write, so a request thread always reads a complete generation.

  fphttpserver 3.2.2 has no bind-address property, so "127.0.0.1 only"
  is enforced by refusing requests whose peer address is not loopback.
  With --lan every peer is accepted and the address to open on a phone
  is printed. }
unit PServer;

{$mode delphi}{$H+}

interface

procedure ServeProgram(const FileName: string; Port: Integer;
  Lan: Boolean);

implementation

uses
  SysUtils, Classes, process, fphttpclient, fphttpserver,
  PSource, PAst, PParser, PTypes, PBuiltins, PChecker, PCodeGen,
  PBundler, PErrors;

type
  { One compiled generation of the page. }
  TSlot = record
    Html: string;
    Err: string;
    Version: string;
  end;

  { The file watcher runs in its own thread: fphttpserver's Active
    property runs the accept loop on the calling thread, and that is
    the main thread. }
  TPascadeServer = class;

  TFileWatcher = class(TThread)
  private
    FServer: TPascadeServer;
  protected
    procedure Execute; override;
  public
    constructor Create(AServer: TPascadeServer);
  end;

  TPascadeServer = class(TFPHTTPServer)
  private
    FFile: string;
    FLan: Boolean;
    FSlots: array[0..1] of TSlot;
    FActive: Integer;
    procedure Bind;
    procedure OnReq(Sender: TObject; var ARequest: TFPHTTPConnectionRequest;
      var AResponse: TFPHTTPConnectionResponse);
  public
    procedure RecompilIfChanged;
  end;

{ ------------------------------------------------------------------ }

constructor TFileWatcher.Create(AServer: TPascadeServer);
begin
  inherited Create(True);
  FServer := AServer;
  FreeOnTerminate := False;
end;

procedure TFileWatcher.Execute;
begin
  while not Terminated do
  begin
    Sleep(200);
    FServer.RecompilIfChanged;
  end;
end;

function FileHash(const FileName: string): string;
{ djb2 over the bytes of the file: a small stable fingerprint. }
var
  S: TSource;
  I: Integer;
  H: Cardinal;
begin
  S := TSource.Load(FileName);
  try
    H := 5381;
    for I := 1 to Length(S.Text) do
      H := (H * 33) xor Ord(S.Text[I]);
    Result := IntToHex(H, 8);
  finally
    S.Free;
  end;
end;

function JsonStr(const S: string): string;
{ A JSON string literal: escapes, quotes and backslashes. }
var
  I: Integer;
  C: Char;
  B: Integer;
begin
  Result := '"';
  for I := 1 to Length(S) do
  begin
    C := S[I];
    B := Ord(C);
    case C of
      '"': Result := Result + '\"';
      '\': Result := Result + '\\';
      #10: Result := Result + '\n';
      #13: Result := Result + '\r';
      #9: Result := Result + '\t';
    else
      if B < 32 then
        Result := Result + '\u' + IntToHex(B, 4)
      else
        Result := Result + C;
    end;
  end;
  Result := Result + '"';
end;

function IsLoopback(const Addr: string): Boolean;
var
  Rest: string;
begin
  if Copy(Addr, 1, 7) = '::ffff:' then
  begin
    Rest := Copy(Addr, 8, Length(Addr));
    Exit(IsLoopback(Rest));
  end;
  Result := (Addr = '127.0.0.1') or (Addr = '::1') or
    (Copy(Addr, 1, 4) = '127.') or (Addr = 'localhost');
end;

function PortBusy(Port: Integer): Boolean;
{ True when something already listens on the port. A refused
  connection means the port is free. }
var
  C: TFPHttpClient;
begin
  C := TFPHttpClient.Create(nil);
  try
    try
      C.Get('http://127.0.0.1:' + IntToStr(Port) + '/');
      Result := True;
    except
      Result := False;
    end;
  finally
    C.Free;
  end;
end;

function LanAddress: string;
{ The IPv4 of the default route, or the first non-loopback, non-tunnel
  address; read through a temp file: simple and does not depend on
  pipe semantics. }
const
  TempName = '/tmp/pascade_lanaddr.txt';
var
  P: TProcess;
  F: TextFile;
begin
  Result := '';
  DeleteFile(TempName);
  P := TProcess.Create(nil);
  try
    P.Executable := '/bin/sh';
    P.Parameters.Add('-c');
    P.Parameters.Add('route -n get default 2>/dev/null ' +
      '| awk ''/interface:/{print $2}'' ' +
      '| xargs -I{} ipconfig getifaddr {} 2>/dev/null ' +
      '> ' + TempName + ' || ' +
      'ifconfig 2>/dev/null | awk ''/inet /&&!/-->/{print $2; exit}'' ' +
      '> ' + TempName);
    P.Options := [];
    P.Execute;
    P.WaitOnExit;
  finally
    P.Free;
  end;
  if FileExists(TempName) then
  begin
    AssignFile(F, TempName);
    Reset(F);
    try
      if not Eof(F) then
        ReadLn(F, Result);
    finally
      CloseFile(F);
    end;
    DeleteFile(TempName);
  end;
  Result := Trim(Result);
end;

{ ------------------------------------------------------------------ }

procedure TPascadeServer.Bind;
begin
  { SPEC 8: without --lan the server listens on 127.0.0.1 only. The
    403 peer check in OnReq stays as a second barrier. }
  if not FLan then
    Address := '127.0.0.1';
  OnRequest := OnReq;
end;

procedure TPascadeServer.RecompilIfChanged;
var
  H: string;
  Html, Err: string;
  Ok: Boolean;
  S: TSource;
  P: TPParser;
  Root: TNode;
  Js: string;
  Other: Integer;
begin
  { only the main thread calls this }
  try
    H := FileHash(FFile);
  except
    on E: Exception do
    begin
      Other := 1 - FActive;
      FSlots[Other] := FSlots[FActive];
      FSlots[Other].Err := 'pascade: cannot read the file: ' + E.Message;
      FActive := Other;
      Exit;
    end;
  end;
  if H = FSlots[FActive].Version then
    Exit;

  { compile: parse, check, generate, bundle. Diagnostics go to stderr
    and into DiagText, so the page shows what the terminal shows. }
  Ok := False;
  Html := '';
  Err := '';
  ResetDiags;
  try
    S := TSource.Load(FFile);
    Src.Free;
    Src := S;
    InitBuiltins;
    P := TPParser.Create;
    try
      Root := P.ParseProgram;
      CheckProgram(Root);
      if ErrorCount = 0 then
      begin
        GenerateJs(Root, Js);
        Bundle(Root.Name, Js, True, Html);
        Ok := True;
      end
      else
        Err := DiagText;
    finally
      P.Free;
    end;
  except
    on E: ECompileError do
      Err := DiagText;
    on E: Exception do
      Err := 'pascade: internal error: ' + E.Message;
  end;

  Other := 1 - FActive;
  if Ok then
  begin
    FSlots[Other].Html := Html;
    FSlots[Other].Err := '';
  end
  else
  begin
    { keep serving the last good page, but show the error; when there
      is none yet, serve the runtime alone so the overlay can appear }
    FSlots[Other].Html := FSlots[FActive].Html;
    if FSlots[Other].Html = '' then
      Bundle('pascade', '', True, FSlots[Other].Html);
    FSlots[Other].Err := Err;
  end;
  FSlots[Other].Version := H;
  FActive := Other;
  if not Ok then
    WriteLn(StdErr, '(the page keeps the last good version; fix the ' +
      'file and save again)');
end;

procedure TPascadeServer.OnReq(Sender: TObject;
  var ARequest: TFPHTTPConnectionRequest;
  var AResponse: TFPHTTPConnectionResponse);
var
  Slot: TSlot;
  Path: string;
  I: Integer;
begin
  if (not FLan) and (not IsLoopback(ARequest.RemoteAddr)) then
  begin
    AResponse.Code := 403;
    AResponse.ContentType := 'text/plain';
    AResponse.Content := 'pascade serve listens on 127.0.0.1 only; ' +
      'start it with --lan to allow other machines';
    Exit;
  end;

  Path := ARequest.URL;
  I := Pos('?', Path);
  if I > 0 then
    Delete(Path, I, Length(Path));

  Slot := FSlots[FActive];

  if Path = '/__version' then
  begin
    AResponse.Code := 200;
    AResponse.ContentType := 'application/json';
    AResponse.Content := '{"version":' + JsonStr(Slot.Version) +
      ',"error":' + JsonStr(Slot.Err) + '}';
  end
  else if (Path = '/') or (Path = '/index.html') then
  begin
    AResponse.Code := 200;
    AResponse.ContentType := 'text/html; charset=utf-8';
    AResponse.Content := Slot.Html;
  end
  else
  begin
    AResponse.Code := 404;
    AResponse.ContentType := 'text/plain';
    AResponse.Content := 'not found';
  end;
end;

{ ------------------------------------------------------------------ }

procedure ServeProgram(const FileName: string; Port: Integer;
  Lan: Boolean);
var
  S: TPascadeServer;
  W: TFileWatcher;
  Addr: string;
begin
  if PortBusy(Port) then
  begin
    WriteLn(StdErr, 'pascade: port ' + IntToStr(Port) + ' is busy');
    WriteLn(StdErr, 'hint: use --port NNNN to pick a free port');
    Halt(2);
  end;

  S := TPascadeServer.Create(nil);
  try
    S.FFile := FileName;
    S.FLan := Lan;
    S.FActive := 0;
    S.FSlots[0].Version := '';
    S.FSlots[1].Version := '';
    S.Port := Port;
    S.Threaded := True;
    S.Bind;
    S.RecompilIfChanged;

    { servers log to stderr; stdout stays clean and is line-buffered
      by the C runtime, which would hide the banner }
    WriteLn(StdErr, 'pascade serve ' + ExtractFileName(FileName) +
      ' on port ' + IntToStr(Port));
    if Lan then
    begin
      Addr := LanAddress;
      if Addr <> '' then
        WriteLn(StdErr, 'open on your phone: http://' + Addr + ':' +
          IntToStr(Port))
      else
        WriteLn(StdErr, 'open on your phone: http://<this machine>:' +
          IntToStr(Port));
    end
    else
      WriteLn(StdErr, 'open http://127.0.0.1:' + IntToStr(Port));
    WriteLn(StdErr, 'press Ctrl+C to stop');
    Flush(StdErr);

    { the accept loop runs on this thread; a watcher thread recompiles }
    W := TFileWatcher.Create(S);
    W.Start;
    S.Active := True;
    W.WaitFor;
    W.Free;
    S.Free;
  finally
    ;
  end;
end;

end.
