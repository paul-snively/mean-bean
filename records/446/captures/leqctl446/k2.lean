inductive K2 (u v : Level) : Type (imax (imax u v) 1) where
  | mk1 : Type 1 → K2 u v
