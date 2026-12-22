// Made by assets/generate-protocol-icons.py from assets/protocols/*.svg. Do not edit.

namespace SnakeKit;

public static class ProtocolIconData
{
    /// The protocol's icon as XAML path markup in a 32 x 32 box (F0: even-odd fill).
    public static string IconPath(this SnakeyProtocol p) => p switch
    {
        SnakeyProtocol.Mamba => "F0 M29 2 Q31 2 30 4 L27 12 Q26 15 22 15 L14 15 L19 19 Q20 20 18 21 L2 30 L11 20 L6 16 Q5 15 6 14 L17 5 Q19 3 22 3 Z M20 10 Q25 10 26 6 Q21 6 20 10Z",
        SnakeyProtocol.Krait => "F0 M2 16 V11 Q2 4 9 4 H12 L9 14 H5 L2 16 Z M15 4 H20 Q25 4 29 11 Q31 14 27 14 H12 Z M18 7 Q19 12 24 11 Q23 7 18 7 Z M30 16 V21 Q30 28 23 28 H20 L23 18 H27 L30 16 Z M17 28 H12 Q7 28 3 21 Q1 18 5 18 H20 Z M14 25 Q13 20 8 21 Q9 25 14 25 Z",
        SnakeyProtocol.Cobra => "F0 M16 2 C8 2 2 7 2 14 Q2 18 6 22 L8 24 V30 H12 V20 Q7 17 7 13 Q9 16 14 17 V30 H18 V17 Q23 16 25 13 Q25 17 20 20 V30 H24 V24 L26 22 Q30 18 30 14 C30 7 24 2 16 2Z M8 8 Q9 13 14 13 Q13 8 8 8Z M24 8 Q23 13 18 13 Q19 8 24 8Z",
        SnakeyProtocol.Viper => "F0 M1 3 L12 5 L16 9 L20 5 L31 3 L27 13 L16 19 L5 13Z M7 8 Q8 13 13 13 Q12 8 7 8Z M25 8 Q24 13 19 13 Q20 8 25 8Z M5 16 L16 22 L27 16 L25 21 L16 26 L7 21Z M9 25 L16 29 L23 25 Q16 37 9 25Z",
        SnakeyProtocol.Boa => "F0 M30 15 Q30 18 27 18 H22 Q20 18 20 15 Q20 12 22 9 C16 4 7 8 7 16 C7 21 11 25 16 25 Q20 25 22 23 C14 24 10 21 10 16 Q10 10 17 10 Q11 21 30 21 Q27 30 16 30 C8 30 2 24 2 16 C2 8 8 2 16 2 Q29 2 30 15Z M27 14 Q27 10 23 10 Q23 14 27 14Z",
        _ => "",
    };
}
