pragma SPARK_Mode (On);

package Opencode_Profiles_Core with
   SPARK_Mode => On
is

   --  Proof-friendly abstract model of the pure OpenCode profile rules.
   --
   --  All string handling lives in the SPARK_Mode Off CLI driver. The core
   --  works over small integers, enums, and fixed-size bounded arrays:
   --    * seat names are mapped to Seat_Kind,
   --    * model/provider prefix tokens are interned to Token_Id 1 .. Max_Tokens
   --      (0 means no leading token or no '/'),
   --    * profile names, default, flag, and selector are mapped to
   --      Profile_Index 1 .. Max_Profiles (0 means absent/unknown),
   --    * fallback model strings are mapped to per-profile Node_Id values
   --      1 .. Max_Nodes for the bounded cycle graph.
   --
   --  Documented CLI assumptions (the equivalence harness respects these;
   --  Python keeps arbitrary-string validation):
   --    * a non-empty provider is one token without '/',
   --    * model references start with "<provider>/" when a provider prefix is
   --      expected,
   --    * input arrays already have unique keys (profile names, shared seats,
   --      per-profile pin seats).
   --
   --  Bounds (inputs beyond these are rejected by the CLI with ERROR BOUNDS):
   --    names (profile, seat, selector, flag, default): Max_Name_Length
   --    provider and model fields:                      Max_Model_Length
   --    profiles:                                       Max_Profiles
   --    shared seats and pins per profile:              Max_Seats
   --    fallbacks per profile:                          Max_Fallbacks
   --    distinct fallback nodes per profile:            Max_Nodes
   --    distinct leading model/provider tokens:         Max_Tokens
   Max_Name_Length : constant := 64;
   Max_Model_Length : constant := 128;
   Max_Profiles : constant := 8;
   Max_Seats : constant := 16;
   Max_Fallbacks : constant := 16;
   Max_Nodes : constant := 32;
   Max_Tokens : constant := 16;

   subtype Token_Id is Natural range 0 .. Max_Tokens;
   subtype Profile_Index is Natural range 0 .. Max_Profiles;
   subtype Node_Id is Natural range 0 .. Max_Nodes;
   subtype Profile_Count_Type is Natural range 0 .. Max_Profiles;
   subtype Seat_Count_Type is Natural range 0 .. Max_Seats;
   subtype Fallback_Count_Type is Natural range 0 .. Max_Fallbacks;
   subtype Node_Count_Type is Natural range 0 .. Max_Nodes;

   type Seat_Kind is
     (Seat_Unknown,
      Seat_Bedrock,
      Seat_Bedrock_Haiku,
      Seat_Bedrock_Opus,
      Seat_Title,
      Seat_Explore,
      Seat_General,
      Seat_Reviewer,
      Seat_Arbiter,
      Seat_Architect,
      Seat_Evidence_Vision,
      Seat_Lite_Assistant,
      Seat_Reader);

   function Is_Shared_Seat (Seat : Seat_Kind) return Boolean is
     (Seat in Seat_Bedrock .. Seat_Bedrock_Opus);

   function Is_Profile_Seat (Seat : Seat_Kind) return Boolean is
     (Seat in Seat_Title .. Seat_Reader);

   type Shared_Record is record
      Seat : Seat_Kind := Seat_Unknown;
      Has_Model : Boolean := False;
      Model_Token : Token_Id := 0;
      Has_Slash : Boolean := False;
   end record;

   type Shared_Array is array (1 .. Max_Seats) of Shared_Record;

   type Pin_Record is record
      Seat : Seat_Kind := Seat_Unknown;
      Has_Model : Boolean := False;
      Model_Token : Token_Id := 0;
      Has_Slash : Boolean := False;
   end record;

   type Pin_Array is array (1 .. Max_Seats) of Pin_Record;

   type Fallback_Record is record
      From_Has : Boolean := False;
      From_Token : Token_Id := 0;
      From_Has_Slash : Boolean := False;
      From_Node : Node_Id := 0;
      To_Has : Boolean := False;
      To_Token : Token_Id := 0;
      To_Has_Slash : Boolean := False;
      To_Node : Node_Id := 0;
   end record;

   type Fallback_Array is array (1 .. Max_Fallbacks) of Fallback_Record;

   Empty_Shared : constant Shared_Record :=
     (Seat => Seat_Unknown,
      Has_Model => False,
      Model_Token => 0,
      Has_Slash => False);

   Empty_Pin : constant Pin_Record :=
     (Seat => Seat_Unknown,
      Has_Model => False,
      Model_Token => 0,
      Has_Slash => False);

   Empty_Fallback : constant Fallback_Record :=
     (From_Has => False,
      From_Token => 0,
      From_Has_Slash => False,
      From_Node => 0,
      To_Has => False,
      To_Token => 0,
      To_Has_Slash => False,
      To_Node => 0);

   type Profile_Record is record
      Provider_Token : Token_Id := 0;
      Has_Primary : Boolean := False;
      Primary_Token : Token_Id := 0;
      Primary_Has_Slash : Boolean := False;
      Pins : Pin_Array := (others => Empty_Pin);
      Pin_Count : Seat_Count_Type := 0;
      Fallbacks : Fallback_Array := (others => Empty_Fallback);
      Fallback_Count : Fallback_Count_Type := 0;
      Node_Count : Node_Count_Type := 0;
   end record;

   type Profile_Array is array (1 .. Max_Profiles) of Profile_Record;

   Empty_Profile : constant Profile_Record :=
     (Provider_Token => 0,
      Has_Primary => False,
      Primary_Token => 0,
      Primary_Has_Slash => False,
      Pins => (others => Empty_Pin),
      Pin_Count => 0,
      Fallbacks => (others => Empty_Fallback),
      Fallback_Count => 0,
      Node_Count => 0);

   type Model_Input is record
      Has_Default : Boolean := False;
      Default_Index : Profile_Index := 0;
      Shared : Shared_Array := (others => Empty_Shared);
      Shared_Count : Seat_Count_Type := 0;
      Profiles : Profile_Array := (others => Empty_Profile);
      Profile_Count : Profile_Count_Type := 0;
      Has_Selector : Boolean := False;
      Selector_Index : Profile_Index := 0;
      Has_Flag : Boolean := False;
      Flag_Index : Profile_Index := 0;
   end record;

   Empty_Input : constant Model_Input :=
     (Has_Default => False,
      Default_Index => 0,
      Shared => (others => Empty_Shared),
      Shared_Count => 0,
      Profiles => (others => Empty_Profile),
      Profile_Count => 0,
      Has_Selector => False,
      Selector_Index => 0,
      Has_Flag => False,
      Flag_Index => 0);

   type Error_Set is record
      Shared_Seats : Boolean := False;
      Profile_Seats : Boolean := False;
      Prefix : Boolean := False;
      Shared_Prefix : Boolean := False;
      Cycle : Boolean := False;
      Default_Error : Boolean := False;
      Empty : Boolean := False;
   end record;

   function Has_Error (Errors : Error_Set) return Boolean is
     (Errors.Shared_Seats
      or else Errors.Profile_Seats
      or else Errors.Prefix
      or else Errors.Shared_Prefix
      or else Errors.Cycle
      or else Errors.Default_Error
      or else Errors.Empty);

   type Source_Kind is (Source_Flag, Source_Selector, Source_Default);

   type Resolve_Status is
     (Resolve_Ok,
      Resolve_Unknown_Flag,
      Resolve_Unknown_Selector,
      Resolve_Default_Missing);

   type Resolve_Result is record
      Status : Resolve_Status := Resolve_Default_Missing;
      Active : Profile_Index := 0;
      Source : Source_Kind := Source_Default;
   end record;

   function Shared_Seats_Error (Input : Model_Input) return Boolean;
   function Profile_Seats_Error (Input : Model_Input) return Boolean;
   function Prefix_Error (Input : Model_Input) return Boolean;
   function Shared_Prefix_Error (Input : Model_Input) return Boolean;
   function Cycle_Error (Input : Model_Input) return Boolean;
   function Default_Error (Input : Model_Input) return Boolean;
   function Empty_Error (Input : Model_Input) return Boolean;
   function Validate (Input : Model_Input) return Error_Set;

   function Resolve (Input : Model_Input) return Resolve_Result
     with Pre => Input.Profile_Count >= 1,
          Post =>
            (if Resolve'Result.Status = Resolve_Ok
             then Resolve'Result.Active in 1 .. Input.Profile_Count
             else Resolve'Result.Active = 0);

end Opencode_Profiles_Core;
