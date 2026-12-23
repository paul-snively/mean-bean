inductive K3 (u v : Level) : Type (imax (imax u v) 1) where
  | mk2 : Type (u+1) → K3 u v
