pragma SPARK_Mode (On);

package body Opencode_Profiles_Core with SPARK_Mode => On is

   function Prefix_Ok
     (Provider_Token : Token_Id;
      Has_Model : Boolean;
      Model_Token : Token_Id;
      Has_Slash : Boolean) return Boolean
   is
     (not Has_Model
      or else Provider_Token = 0
      or else (Has_Slash and then Model_Token = Provider_Token));

   function Valid_Edge
     (Provider_Token : Token_Id;
      Edge : Fallback_Record) return Boolean
   is
     (Edge.From_Has
      and then Edge.To_Has
      and then
        (Provider_Token = 0
         or else
           (Edge.From_Has_Slash
            and then Edge.From_Token = Provider_Token
            and then Edge.To_Has_Slash
            and then Edge.To_Token = Provider_Token)));

   function Shared_Seats_Error (Input : Model_Input) return Boolean is
      Seen : array (Seat_Kind) of Boolean := (others => False);
      Invalid : Boolean := False;
   begin
      for I in 1 .. Input.Shared_Count loop
         if Input.Shared (I).Has_Model then
            if Is_Shared_Seat (Input.Shared (I).Seat) then
               Seen (Input.Shared (I).Seat) := True;
            else
               Invalid := True;
            end if;
         end if;
      end loop;
      return Invalid
        or else not
          (Seen (Seat_Bedrock)
           and then Seen (Seat_Bedrock_Haiku)
           and then Seen (Seat_Bedrock_Opus));
   end Shared_Seats_Error;

   function Profile_Seats_Error (Input : Model_Input) return Boolean is
   begin
      for P in 1 .. Input.Profile_Count loop
         declare
            Seen : array (Seat_Kind) of Boolean := (others => False);
            Invalid : Boolean := False;
         begin
            for I in 1 .. Input.Profiles (P).Pin_Count loop
               if Input.Profiles (P).Pins (I).Has_Model then
                  if Is_Profile_Seat (Input.Profiles (P).Pins (I).Seat) then
                     Seen (Input.Profiles (P).Pins (I).Seat) := True;
                  else
                     Invalid := True;
                  end if;
               end if;
            end loop;
            if Invalid
              or else not
                (Seen (Seat_Title)
                 and then Seen (Seat_Explore)
                 and then Seen (Seat_General)
                 and then Seen (Seat_Reviewer)
                 and then Seen (Seat_Arbiter)
                 and then Seen (Seat_Architect)
                 and then Seen (Seat_Evidence_Vision)
                 and then Seen (Seat_Lite_Assistant)
                 and then Seen (Seat_Reader))
            then
               return True;
            end if;
         end;
      end loop;
      return False;
   end Profile_Seats_Error;

   function Profile_Prefix_Error (Profile : Profile_Record) return Boolean is
   begin
      if not Prefix_Ok
        (Profile.Provider_Token,
         Profile.Has_Primary,
         Profile.Primary_Token,
         Profile.Primary_Has_Slash)
      then
         return True;
      end if;
      for I in 1 .. Profile.Pin_Count loop
         if not Prefix_Ok
           (Profile.Provider_Token,
            Profile.Pins (I).Has_Model,
            Profile.Pins (I).Model_Token,
            Profile.Pins (I).Has_Slash)
         then
            return True;
         end if;
      end loop;
      for F in 1 .. Profile.Fallback_Count loop
         if not Prefix_Ok
           (Profile.Provider_Token,
            Profile.Fallbacks (F).From_Has,
            Profile.Fallbacks (F).From_Token,
            Profile.Fallbacks (F).From_Has_Slash)
           or else not Prefix_Ok
             (Profile.Provider_Token,
              Profile.Fallbacks (F).To_Has,
              Profile.Fallbacks (F).To_Token,
              Profile.Fallbacks (F).To_Has_Slash)
         then
            return True;
         end if;
      end loop;
      return False;
   end Profile_Prefix_Error;

   function Prefix_Error (Input : Model_Input) return Boolean is
   begin
      for P in 1 .. Input.Profile_Count loop
         if Profile_Prefix_Error (Input.Profiles (P)) then
            return True;
         end if;
      end loop;
      return False;
   end Prefix_Error;

   function Shared_Prefix_Error (Input : Model_Input) return Boolean is
   begin
      for I in 1 .. Input.Shared_Count loop
         if Input.Shared (I).Has_Model
           and then Input.Shared (I).Has_Slash
           and then Input.Shared (I).Model_Token > 0
         then
            for P in 1 .. Input.Profile_Count loop
               if Input.Profiles (P).Provider_Token > 0
                 and then Input.Shared (I).Model_Token
                   = Input.Profiles (P).Provider_Token
               then
                  return True;
               end if;
            end loop;
         end if;
      end loop;
      return False;
   end Shared_Prefix_Error;

   function Has_Cycle_Profile (Profile : Profile_Record) return Boolean is
      Removed : array (1 .. Max_Nodes) of Boolean := (others => False);
      Steps : Node_Count_Type := Profile.Node_Count;
   begin
      while Steps > 0 loop
         pragma Loop_Invariant (Steps <= Profile.Node_Count);
         pragma Loop_Variant (Decreases => Steps);
         declare
            Source_Found : Boolean := False;
         begin
            for S in 1 .. Profile.Node_Count loop
               if not Removed (S) then
                  declare
                     Incoming : Boolean := False;
                  begin
                     for E in 1 .. Profile.Fallback_Count loop
                        if Valid_Edge
                          (Profile.Provider_Token,
                           Profile.Fallbacks (E))
                          and then Profile.Fallbacks (E).To_Node = S
                          and then Profile.Fallbacks (E).From_Node
                            in 1 .. Profile.Node_Count
                          and then not Removed
                            (Profile.Fallbacks (E).From_Node)
                        then
                           Incoming := True;
                        end if;
                     end loop;
                     if not Incoming then
                        Removed (S) := True;
                        Source_Found := True;
                     end if;
                  end;
               end if;
            end loop;
            if not Source_Found then
               exit;
            end if;
         end;
         Steps := Steps - 1;
      end loop;
      for S in 1 .. Profile.Node_Count loop
         if not Removed (S) then
            return True;
         end if;
      end loop;
      return False;
   end Has_Cycle_Profile;

   function Cycle_Error (Input : Model_Input) return Boolean is
   begin
      for P in 1 .. Input.Profile_Count loop
         if Has_Cycle_Profile (Input.Profiles (P)) then
            return True;
         end if;
      end loop;
      return False;
   end Cycle_Error;

   function Default_Error (Input : Model_Input) return Boolean is
   begin
      return (not Input.Has_Default)
        or else (Input.Profile_Count > 0 and then Input.Default_Index = 0);
   end Default_Error;

   function Empty_Error (Input : Model_Input) return Boolean is
   begin
      if Input.Profile_Count = 0 then
         return True;
      end if;
      for I in 1 .. Input.Shared_Count loop
         if not Input.Shared (I).Has_Model then
            return True;
         end if;
      end loop;
      for P in 1 .. Input.Profile_Count loop
         if Input.Profiles (P).Provider_Token = 0
           or else not Input.Profiles (P).Has_Primary
           or else Input.Profiles (P).Fallback_Count = 0
         then
            return True;
         end if;
         for I in 1 .. Input.Profiles (P).Pin_Count loop
            if not Input.Profiles (P).Pins (I).Has_Model then
               return True;
            end if;
         end loop;
         for F in 1 .. Input.Profiles (P).Fallback_Count loop
            if not Input.Profiles (P).Fallbacks (F).From_Has
              or else not Input.Profiles (P).Fallbacks (F).To_Has
            then
               return True;
            end if;
         end loop;
      end loop;
      return False;
   end Empty_Error;

   function Validate (Input : Model_Input) return Error_Set is
      Errors : Error_Set;
   begin
      Errors.Shared_Seats := Shared_Seats_Error (Input);
      Errors.Profile_Seats := Profile_Seats_Error (Input);
      Errors.Prefix := Prefix_Error (Input);
      Errors.Shared_Prefix := Shared_Prefix_Error (Input);
      Errors.Cycle := Cycle_Error (Input);
      Errors.Default_Error := Default_Error (Input);
      Errors.Empty := Empty_Error (Input);
      return Errors;
   end Validate;

   function Resolve (Input : Model_Input) return Resolve_Result is
      Result : Resolve_Result;
   begin
      if Input.Has_Flag then
         if Input.Flag_Index in 1 .. Input.Profile_Count then
            Result.Status := Resolve_Ok;
            Result.Active := Input.Flag_Index;
            Result.Source := Source_Flag;
         else
            Result.Status := Resolve_Unknown_Flag;
            Result.Active := 0;
            Result.Source := Source_Flag;
         end if;
      elsif Input.Has_Selector then
         if Input.Selector_Index in 1 .. Input.Profile_Count then
            Result.Status := Resolve_Ok;
            Result.Active := Input.Selector_Index;
            Result.Source := Source_Selector;
         else
            Result.Status := Resolve_Unknown_Selector;
            Result.Active := 0;
            Result.Source := Source_Selector;
         end if;
      else
         if Input.Default_Index in 1 .. Input.Profile_Count then
            Result.Status := Resolve_Ok;
            Result.Active := Input.Default_Index;
            Result.Source := Source_Default;
         else
            Result.Status := Resolve_Default_Missing;
            Result.Active := 0;
            Result.Source := Source_Default;
         end if;
      end if;
      return Result;
   end Resolve;

end Opencode_Profiles_Core;
