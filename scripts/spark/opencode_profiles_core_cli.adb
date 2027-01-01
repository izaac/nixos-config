pragma SPARK_Mode (Off);

with Ada.Text_IO;

with Opencode_Profiles_Core;

--  CLI driver for the proved Opencode_Profiles_Core package.
--
--  This wrapper is compiled with SPARK_Mode Off and uses only bounded
--  fixed-size buffers and Ada.Text_IO (no heap, containers, or access
--  types). Its only job is to parse the line protocol on standard input,
--  intern string tokens into the core's integer model, call the proved
--  core, and print deterministic result lines.
--
--  Line protocol (one command per line, single-space separated tokens):
--    DEFAULT <name>                 profile default_profile (~ for empty)
--    SHARED <seat> <model>          one [agents] shared seat (model ~ empty)
--    PROFILE <name> <provider>      one [profiles.<name>] table (provider ~ empty)
--    PRIMARY <profile> <model>      profile primary_model (model ~ empty)
--    PIN <profile> <seat> <model>   one profile seat pin (model ~ empty)
--    FALLBACK <profile> <from> <to> one fallback edge (from/to ~ empty)
--    SELECTOR none|<name>           selector absent, present name, or ~ blank
--    FLAG none|<name>               --profile override absent, present, or ~ blank
--    END                            end of input (required)
--
--  Rules:
--    - PROFILE lines must appear before PRIMARY/PIN/FALLBACK lines for that
--      profile.
--    - Profile names, seat names, selector, flag, and default names must be
--      non-empty tokens (no ~ unless empty is allowed) at most
--      Max_Name_Length bytes; unique per key where applicable.
--    - Provider and model tokens are at most Max_Model_Length bytes. A
--      non-empty provider must be one token containing no '/'.
--    - Leading model/provider tokens before the first '/' are interned to
--      Token_Id 1 .. Max_Tokens; 0 means no leading token or no slash.
--    - Fallback from/to strings are interned per profile to Node_Id
--      1 .. Max_Nodes for the bounded cycle graph.
--    - Empty protocol lines, unknown commands, extra tokens, duplicate
--      singletons (DEFAULT/SELECTOR/FLAG/END), lines after END, missing END,
--      missing DEFAULT, duplicate keys, over-limit counts/tokens, and lines
--      longer than Max_Line are protocol errors: the driver prints VALID 0
--      plus ERROR BOUNDS.
--    - Missing SELECTOR or FLAG lines mean absent (same as none).
--
--  Output:
--    VALID 1            validation passed; followed by ACTIVE or RESOLVE_ERROR
--    VALID 0            validation failed; followed by one ERROR <category>
--                       line per distinct failing category in canonical order:
--                       SHARED_SEATS, PROFILE_SEATS, PREFIX, SHARED_PREFIX,
--                       CYCLE, DEFAULT, EMPTY
--    ACTIVE <name> <source>       source is flag, selector, or default
--    RESOLVE_ERROR <category>     UNKNOWN_FLAG, UNKNOWN_SELECTOR, or DEFAULT
--    ERROR BOUNDS       protocol error; resolution is not attempted
--
--  Exit status is 0 after any processed input (including a BOUNDS error).

procedure Opencode_Profiles_Core_CLI is
   use type Opencode_Profiles_Core.Resolve_Status;
   use type Opencode_Profiles_Core.Source_Kind;

   Max_Line : constant := 1024;
   Max_Line_Tokens : constant := 5;
   Max_Tokens : constant := Opencode_Profiles_Core.Max_Tokens;
   Max_Nodes : constant := Opencode_Profiles_Core.Max_Nodes;
   Max_Profiles : constant := Opencode_Profiles_Core.Max_Profiles;
   Max_Seats : constant := Opencode_Profiles_Core.Max_Seats;
   Max_Fallbacks : constant := Opencode_Profiles_Core.Max_Fallbacks;
   Max_Name : constant := Opencode_Profiles_Core.Max_Name_Length;
   Max_Model : constant := Opencode_Profiles_Core.Max_Model_Length;

   type Index_Array is array (1 .. Max_Line_Tokens) of Natural;

   type Cli_String is record
      Len : Natural := 0;
      Data : String (1 .. Max_Model) := (others => ' ');
   end record;

   Empty_Cli : constant Cli_String := (Len => 0, Data => (others => ' '));

   type Model_Info is record
      Present : Boolean := False;
      Token : Opencode_Profiles_Core.Token_Id := 0;
      Has_Slash : Boolean := False;
   end record;

   Input : Opencode_Profiles_Core.Model_Input :=
     Opencode_Profiles_Core.Empty_Input;
   Profile_Names : array (1 .. Max_Profiles) of Cli_String :=
     (others => Empty_Cli);
   Pin_Seat_Names : array (1 .. Max_Profiles, 1 .. Max_Seats) of Cli_String :=
     (others => (others => Empty_Cli));
   Shared_Seat_Names : array (1 .. Max_Seats) of Cli_String :=
     (others => Empty_Cli);
   Tokens : array (1 .. Max_Tokens) of Cli_String := (others => Empty_Cli);
   Token_Count : Natural range 0 .. Max_Tokens := 0;
   Nodes : array (1 .. Max_Profiles, 1 .. Max_Nodes) of Cli_String :=
     (others => (others => Empty_Cli));
   Node_Count : array (1 .. Max_Profiles) of Natural range 0 .. Max_Nodes :=
     (others => 0);
   Primary_Seen : array (1 .. Max_Profiles) of Boolean :=
     (others => False);
   Default_Str : Cli_String := Empty_Cli;
   Selector_Str : Cli_String := Empty_Cli;
   Flag_Str : Cli_String := Empty_Cli;
   Has_Selector_Str : Boolean := False;
   Has_Flag_Str : Boolean := False;
   Seen_Default : Boolean := False;
   Seen_Selector : Boolean := False;
   Seen_Flag : Boolean := False;
   Seen_End : Boolean := False;
   Bad : Boolean := False;

   function Equal_Cli (Left, Right : Cli_String) return Boolean is
   begin
      if Left.Len /= Right.Len then
         return False;
      end if;
      for I in 1 .. Left.Len loop
         if Left.Data (I) /= Right.Data (I) then
            return False;
         end if;
      end loop;
      return True;
   end Equal_Cli;

   function Cli_Is (Value : Cli_String; Lit : String) return Boolean is
   begin
      if Value.Len /= Lit'Length then
         return False;
      end if;
      for I in 1 .. Lit'Length loop
         if Value.Data (I) /= Lit (Lit'First + I - 1) then
            return False;
         end if;
      end loop;
      return True;
   end Cli_Is;

   procedure Set_Cli
     (Target : out Cli_String;
      Line : String;
      First, Last : Natural)
   is
      Len : constant Natural := Last - First + 1;
   begin
      Target := Empty_Cli;
      Target.Len := Len;
      for I in 1 .. Len loop
         Target.Data (I) := Line (First + I - 1);
      end loop;
   end Set_Cli;

   procedure Tokenize
     (Line : String;
      Firsts : out Index_Array;
      Lasts : out Index_Array;
      Count : out Natural;
      Ok : out Boolean)
   is
      Pos : Natural := Line'First;
   begin
      Firsts := (others => 0);
      Lasts := (others => 0);
      Count := 0;
      Ok := True;
      if Line'Length = 0 then
         return;
      end if;
      while Pos <= Line'Last loop
         while Pos <= Line'Last and then Line (Pos) = ' ' loop
            Pos := Pos + 1;
         end loop;
         exit when Pos > Line'Last;
         if Count = Max_Line_Tokens then
            Ok := False;
            return;
         end if;
         Count := Count + 1;
         Firsts (Count) := Pos;
         while Pos <= Line'Last and then Line (Pos) /= ' ' loop
            Pos := Pos + 1;
         end loop;
         Lasts (Count) := Pos - 1;
      end loop;
   end Tokenize;

   function Tok_Is
     (Line : String; First, Last : Natural; Lit : String) return Boolean
   is
   begin
      if First = 0 or else First > Last then
         return False;
      end if;
      if Last - First + 1 /= Lit'Length then
         return False;
      end if;
      for I in 1 .. Lit'Length loop
         if Line (First + I - 1) /= Lit (Lit'First + I - 1) then
            return False;
         end if;
      end loop;
      return True;
   end Tok_Is;

   procedure Load_Name
     (Line : String;
      First, Last : Natural;
      Target : out Cli_String;
      Allow_Empty : Boolean;
      Ok : in out Boolean)
   is
   begin
      Target := Empty_Cli;
      if First = 0 or else First > Last then
         Ok := False;
         return;
      end if;
      if Last - First + 1 = 1 and then Line (First) = '~' then
         if not Allow_Empty then
            Ok := False;
         end if;
         return;
      end if;
      if Last - First + 1 > Max_Name then
         Ok := False;
         return;
      end if;
      Set_Cli (Target, Line, First, Last);
   end Load_Name;

   procedure Load_Model
     (Line : String;
      First, Last : Natural;
      Target : out Cli_String;
      Ok : in out Boolean)
   is
   begin
      Target := Empty_Cli;
      if First = 0 or else First > Last then
         Ok := False;
         return;
      end if;
      if Last - First + 1 = 1 and then Line (First) = '~' then
         return;
      end if;
      if Last - First + 1 > Max_Model then
         Ok := False;
         return;
      end if;
      Set_Cli (Target, Line, First, Last);
   end Load_Model;

   function Intern_Token
     (Tok : Cli_String; Ok : in out Boolean)
      return Opencode_Profiles_Core.Token_Id
   is
   begin
      if not Ok then
         return 0;
      end if;
      for I in 1 .. Token_Count loop
         if Equal_Cli (Tokens (I), Tok) then
            return Opencode_Profiles_Core.Token_Id (I);
         end if;
      end loop;
      if Token_Count >= Max_Tokens then
         Ok := False;
         return 0;
      end if;
      Token_Count := Token_Count + 1;
      Tokens (Token_Count) := Tok;
      return Opencode_Profiles_Core.Token_Id (Token_Count);
   end Intern_Token;

   function Analyze_Model
     (Model_Str : Cli_String; Ok : in out Boolean) return Model_Info
   is
      Info : Model_Info;
      Slash : Natural := 0;
      Prefix : Cli_String := Empty_Cli;
   begin
      if Model_Str.Len = 0 then
         return Info;
      end if;
      Info.Present := True;
      for I in 1 .. Model_Str.Len loop
         if Slash = 0 and then Model_Str.Data (I) = '/' then
            Slash := I;
         end if;
      end loop;
      if Slash = 0 then
         return Info;
      end if;
      Info.Has_Slash := True;
      if Slash = 1 then
         return Info;
      end if;
      Prefix.Len := Slash - 1;
      for I in 1 .. Prefix.Len loop
         Prefix.Data (I) := Model_Str.Data (I);
      end loop;
      Info.Token := Intern_Token (Prefix, Ok);
      return Info;
   end Analyze_Model;

   function Map_Seat (Seat : Cli_String) return Opencode_Profiles_Core.Seat_Kind is
   begin
      if Cli_Is (Seat, "bedrock") then
         return Opencode_Profiles_Core.Seat_Bedrock;
      elsif Cli_Is (Seat, "bedrock-haiku") then
         return Opencode_Profiles_Core.Seat_Bedrock_Haiku;
      elsif Cli_Is (Seat, "bedrock-opus") then
         return Opencode_Profiles_Core.Seat_Bedrock_Opus;
      elsif Cli_Is (Seat, "title") then
         return Opencode_Profiles_Core.Seat_Title;
      elsif Cli_Is (Seat, "explore") then
         return Opencode_Profiles_Core.Seat_Explore;
      elsif Cli_Is (Seat, "general") then
         return Opencode_Profiles_Core.Seat_General;
      elsif Cli_Is (Seat, "reviewer") then
         return Opencode_Profiles_Core.Seat_Reviewer;
      elsif Cli_Is (Seat, "arbiter") then
         return Opencode_Profiles_Core.Seat_Arbiter;
      elsif Cli_Is (Seat, "architect") then
         return Opencode_Profiles_Core.Seat_Architect;
      elsif Cli_Is (Seat, "evidence-vision") then
         return Opencode_Profiles_Core.Seat_Evidence_Vision;
      elsif Cli_Is (Seat, "lite-assistant") then
         return Opencode_Profiles_Core.Seat_Lite_Assistant;
      elsif Cli_Is (Seat, "reader") then
         return Opencode_Profiles_Core.Seat_Reader;
      else
         return Opencode_Profiles_Core.Seat_Unknown;
      end if;
   end Map_Seat;

   function Find_Profile_Str (Name : Cli_String) return Natural is
   begin
      for P in 1 .. Input.Profile_Count loop
         if Equal_Cli (Profile_Names (P), Name) then
            return P;
         end if;
      end loop;
      return 0;
   end Find_Profile_Str;

   function Intern_Node
     (P : Natural; Name : Cli_String; Ok : in out Boolean) return Natural
   is
   begin
      if not Ok then
         return 0;
      end if;
      if P < 1 or else P > Max_Profiles then
         Ok := False;
         return 0;
      end if;
      for I in 1 .. Node_Count (P) loop
         if Equal_Cli (Nodes (P, I), Name) then
            return I;
         end if;
      end loop;
      if Node_Count (P) >= Max_Nodes then
         Ok := False;
         return 0;
      end if;
      Node_Count (P) := Node_Count (P) + 1;
      Nodes (P, Node_Count (P)) := Name;
      return Node_Count (P);
   end Intern_Node;

   procedure Process_Line (Line : String; Len : Natural; Too_Long : Boolean) is
      Firsts : Index_Array;
      Lasts : Index_Array;
      Count : Natural := 0;
      Ok : Boolean := True;
      Name : Cli_String := Empty_Cli;
      Seat_Str : Cli_String := Empty_Cli;
      Provider_Str : Cli_String := Empty_Cli;
      Model_Str : Cli_String := Empty_Cli;
      From_Str : Cli_String := Empty_Cli;
      To_Str : Cli_String := Empty_Cli;
      Target : Cli_String := Empty_Cli;
      P : Natural := 0;
      Duplicate : Boolean := False;
      Provider_Token : Opencode_Profiles_Core.Token_Id := 0;
      Info : Model_Info;
      From_Info : Model_Info;
      To_Info : Model_Info;
      From_Node : Natural := 0;
      To_Node : Natural := 0;
   begin
      if Too_Long or else Bad then
         Bad := True;
         return;
      end if;
      if Seen_End then
         Bad := True;
         return;
      end if;

      Tokenize (Line (1 .. Len), Firsts, Lasts, Count, Ok);
      if not Ok or else Count = 0 then
         Bad := True;
         return;
      end if;

      if Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "DEFAULT") then
         if Count /= 2 or else Seen_Default then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Default_Str, True, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Seen_Default := True;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "SHARED") then
         if Count /= 3
           or else Input.Shared_Count >= Max_Seats
         then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Seat_Str, False, Ok);
         Load_Model (Line (1 .. Len), Firsts (3), Lasts (3), Model_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Duplicate := False;
         for J in 1 .. Input.Shared_Count loop
            if Equal_Cli (Shared_Seat_Names (J), Seat_Str) then
               Duplicate := True;
            end if;
         end loop;
         if Duplicate then
            Bad := True;
            return;
         end if;
         Info := Analyze_Model (Model_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Input.Shared_Count := Input.Shared_Count + 1;
         declare
            K : constant Natural := Input.Shared_Count;
         begin
            Shared_Seat_Names (K) := Seat_Str;
            Input.Shared (K).Seat := Map_Seat (Seat_Str);
            Input.Shared (K).Has_Model := Info.Present;
            Input.Shared (K).Model_Token := Info.Token;
            Input.Shared (K).Has_Slash := Info.Has_Slash;
         end;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "PROFILE") then
         if Count /= 3
           or else Input.Profile_Count >= Max_Profiles
         then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Name, False, Ok);
         Load_Model (Line (1 .. Len), Firsts (3), Lasts (3), Provider_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Duplicate := False;
         for J in 1 .. Input.Profile_Count loop
            if Equal_Cli (Profile_Names (J), Name) then
               Duplicate := True;
            end if;
         end loop;
         if Duplicate then
            Bad := True;
            return;
         end if;
         if Provider_Str.Len > 0 then
            for I in 1 .. Provider_Str.Len loop
               if Provider_Str.Data (I) = '/' then
                  Bad := True;
                  return;
               end if;
            end loop;
            Provider_Token := Intern_Token (Provider_Str, Ok);
            if not Ok then
               Bad := True;
               return;
            end if;
         end if;
         Input.Profile_Count := Input.Profile_Count + 1;
         declare
            K : constant Natural := Input.Profile_Count;
         begin
            Profile_Names (K) := Name;
            Input.Profiles (K) := Opencode_Profiles_Core.Empty_Profile;
            Input.Profiles (K).Provider_Token := Provider_Token;
            Primary_Seen (K) := False;
            Node_Count (K) := 0;
         end;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "PRIMARY") then
         if Count /= 3 then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Target, False, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         P := Find_Profile_Str (Target);
         if P = 0 or else Primary_Seen (P) then
            Bad := True;
            return;
         end if;
         Load_Model (Line (1 .. Len), Firsts (3), Lasts (3), Model_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Info := Analyze_Model (Model_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Input.Profiles (P).Has_Primary := Info.Present;
         Input.Profiles (P).Primary_Token := Info.Token;
         Input.Profiles (P).Primary_Has_Slash := Info.Has_Slash;
         Primary_Seen (P) := True;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "PIN") then
         if Count /= 4 then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Target, False, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         P := Find_Profile_Str (Target);
         if P = 0
           or else Input.Profiles (P).Pin_Count >= Max_Seats
         then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (3), Lasts (3), Seat_Str, False, Ok);
         Load_Model (Line (1 .. Len), Firsts (4), Lasts (4), Model_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Duplicate := False;
         for J in 1 .. Input.Profiles (P).Pin_Count loop
            if Equal_Cli (Pin_Seat_Names (P, J), Seat_Str) then
               Duplicate := True;
            end if;
         end loop;
         if Duplicate then
            Bad := True;
            return;
         end if;
         Info := Analyze_Model (Model_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         Input.Profiles (P).Pin_Count :=
           Input.Profiles (P).Pin_Count + 1;
         declare
            K : constant Natural := Input.Profiles (P).Pin_Count;
         begin
            Pin_Seat_Names (P, K) := Seat_Str;
            Input.Profiles (P).Pins (K).Seat := Map_Seat (Seat_Str);
            Input.Profiles (P).Pins (K).Has_Model := Info.Present;
            Input.Profiles (P).Pins (K).Model_Token := Info.Token;
            Input.Profiles (P).Pins (K).Has_Slash := Info.Has_Slash;
         end;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "FALLBACK") then
         if Count /= 4 then
            Bad := True;
            return;
         end if;
         Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Target, False, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         P := Find_Profile_Str (Target);
         if P = 0
           or else Input.Profiles (P).Fallback_Count >= Max_Fallbacks
         then
            Bad := True;
            return;
         end if;
         Load_Model (Line (1 .. Len), Firsts (3), Lasts (3), From_Str, Ok);
         Load_Model (Line (1 .. Len), Firsts (4), Lasts (4), To_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         From_Info := Analyze_Model (From_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         To_Info := Analyze_Model (To_Str, Ok);
         if not Ok then
            Bad := True;
            return;
         end if;
         if From_Info.Present then
            From_Node := Intern_Node (P, From_Str, Ok);
            if not Ok then
               Bad := True;
               return;
            end if;
         end if;
         if To_Info.Present then
            To_Node := Intern_Node (P, To_Str, Ok);
            if not Ok then
               Bad := True;
               return;
            end if;
         end if;
         Input.Profiles (P).Fallback_Count :=
           Input.Profiles (P).Fallback_Count + 1;
         declare
            K : constant Natural := Input.Profiles (P).Fallback_Count;
         begin
            Input.Profiles (P).Fallbacks (K).From_Has := From_Info.Present;
            Input.Profiles (P).Fallbacks (K).From_Token := From_Info.Token;
            Input.Profiles (P).Fallbacks (K).From_Has_Slash := From_Info.Has_Slash;
            Input.Profiles (P).Fallbacks (K).From_Node :=
              Opencode_Profiles_Core.Node_Id (From_Node);
            Input.Profiles (P).Fallbacks (K).To_Has := To_Info.Present;
            Input.Profiles (P).Fallbacks (K).To_Token := To_Info.Token;
            Input.Profiles (P).Fallbacks (K).To_Has_Slash := To_Info.Has_Slash;
            Input.Profiles (P).Fallbacks (K).To_Node :=
              Opencode_Profiles_Core.Node_Id (To_Node);
         end;
         Input.Profiles (P).Node_Count :=
           Opencode_Profiles_Core.Node_Count_Type (Node_Count (P));

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "SELECTOR") then
         if Count /= 2 or else Seen_Selector then
            Bad := True;
            return;
         end if;
         Seen_Selector := True;
         if Tok_Is (Line (1 .. Len), Firsts (2), Lasts (2), "none") then
            Has_Selector_Str := False;
            Selector_Str := Empty_Cli;
         else
            Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Selector_Str, True, Ok);
            if not Ok then
               Bad := True;
               return;
            end if;
            Has_Selector_Str := True;
         end if;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "FLAG") then
         if Count /= 2 or else Seen_Flag then
            Bad := True;
            return;
         end if;
         Seen_Flag := True;
         if Tok_Is (Line (1 .. Len), Firsts (2), Lasts (2), "none") then
            Has_Flag_Str := False;
            Flag_Str := Empty_Cli;
         else
            Load_Name (Line (1 .. Len), Firsts (2), Lasts (2), Flag_Str, True, Ok);
            if not Ok then
               Bad := True;
               return;
            end if;
            Has_Flag_Str := True;
         end if;

      elsif Tok_Is (Line (1 .. Len), Firsts (1), Lasts (1), "END") then
         if Count /= 1 then
            Bad := True;
            return;
         end if;
         Seen_End := True;

      else
         Bad := True;
         return;
      end if;
   end Process_Line;

   procedure Print_Result is
      Errors : Opencode_Profiles_Core.Error_Set;
      Result : Opencode_Profiles_Core.Resolve_Result;
      Found : Natural := 0;
   begin
      if Bad or else not Seen_Default or else not Seen_End then
         Ada.Text_IO.Put_Line ("VALID 0");
         Ada.Text_IO.Put_Line ("ERROR BOUNDS");
         return;
      end if;
      Input.Has_Default := Default_Str.Len > 0;
      Input.Default_Index := 0;
      if Input.Has_Default then
         Found := Find_Profile_Str (Default_Str);
         Input.Default_Index := Opencode_Profiles_Core.Profile_Index (Found);
      end if;
      Input.Has_Selector := Has_Selector_Str;
      Input.Selector_Index := 0;
      if Has_Selector_Str then
         Found := Find_Profile_Str (Selector_Str);
         Input.Selector_Index := Opencode_Profiles_Core.Profile_Index (Found);
      end if;
      Input.Has_Flag := Has_Flag_Str;
      Input.Flag_Index := 0;
      if Has_Flag_Str then
         Found := Find_Profile_Str (Flag_Str);
         Input.Flag_Index := Opencode_Profiles_Core.Profile_Index (Found);
      end if;

      Errors := Opencode_Profiles_Core.Validate (Input);
      if Opencode_Profiles_Core.Has_Error (Errors) then
         Ada.Text_IO.Put_Line ("VALID 0");
         if Errors.Shared_Seats then
            Ada.Text_IO.Put_Line ("ERROR SHARED_SEATS");
         end if;
         if Errors.Profile_Seats then
            Ada.Text_IO.Put_Line ("ERROR PROFILE_SEATS");
         end if;
         if Errors.Prefix then
            Ada.Text_IO.Put_Line ("ERROR PREFIX");
         end if;
         if Errors.Shared_Prefix then
            Ada.Text_IO.Put_Line ("ERROR SHARED_PREFIX");
         end if;
         if Errors.Cycle then
            Ada.Text_IO.Put_Line ("ERROR CYCLE");
         end if;
         if Errors.Default_Error then
            Ada.Text_IO.Put_Line ("ERROR DEFAULT");
         end if;
         if Errors.Empty then
            Ada.Text_IO.Put_Line ("ERROR EMPTY");
         end if;
      else
         Ada.Text_IO.Put_Line ("VALID 1");
         Result := Opencode_Profiles_Core.Resolve (Input);
         case Result.Status is
            when Opencode_Profiles_Core.Resolve_Ok =>
               Ada.Text_IO.Put ("ACTIVE ");
               Ada.Text_IO.Put
                 (Profile_Names (Result.Active).Data
                    (1 .. Profile_Names (Result.Active).Len));
               Ada.Text_IO.Put (" ");
               case Result.Source is
                  when Opencode_Profiles_Core.Source_Flag =>
                     Ada.Text_IO.Put_Line ("flag");
                  when Opencode_Profiles_Core.Source_Selector =>
                     Ada.Text_IO.Put_Line ("selector");
                  when Opencode_Profiles_Core.Source_Default =>
                     Ada.Text_IO.Put_Line ("default");
               end case;
            when Opencode_Profiles_Core.Resolve_Unknown_Flag =>
               Ada.Text_IO.Put_Line ("RESOLVE_ERROR UNKNOWN_FLAG");
            when Opencode_Profiles_Core.Resolve_Unknown_Selector =>
               Ada.Text_IO.Put_Line ("RESOLVE_ERROR UNKNOWN_SELECTOR");
            when Opencode_Profiles_Core.Resolve_Default_Missing =>
               Ada.Text_IO.Put_Line ("RESOLVE_ERROR DEFAULT");
         end case;
      end if;
   end Print_Result;

   Ch : Character;
begin
   while not Ada.Text_IO.End_Of_File loop
      declare
         Buf : String (1 .. Max_Line);
         Len : Natural := 0;
         Too_Long : Boolean := False;
      begin
         while not Ada.Text_IO.End_Of_Line loop
            Ada.Text_IO.Get (Ch);
            if Len < Max_Line then
               Len := Len + 1;
               Buf (Len) := Ch;
            else
               Too_Long := True;
            end if;
         end loop;
         if not Ada.Text_IO.End_Of_File then
            Ada.Text_IO.Skip_Line;
         end if;
         Process_Line (Buf (1 .. Len), Len, Too_Long);
      end;
   end loop;
   Print_Result;
end Opencode_Profiles_Core_CLI;
