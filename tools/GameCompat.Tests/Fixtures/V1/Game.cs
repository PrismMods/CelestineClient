// A stand-in for an old game build's code.
public class GameTracker
{
    public int Score { get; set; }
    public void AddHit(float angle) { }
    public void AddHit(float angle, bool auto) { }
}

public class GameController
{
    public class State { }
    public static int OnlyInV1() => 1;
}
