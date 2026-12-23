inductive K4 (u v : Level) : Type (imax (imax u v) 1) where
  | mk3 : Type (v+1) → K4 u v
