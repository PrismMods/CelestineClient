// A stand-in for a newer game build's code: adds addedLater, drops OnlyInV1.
public class GameTracker
{
    public int Score { get; set; }
    private float addedLater;
    public void AddHit(float angle) { addedLater += angle; }
    public void AddHit(float angle, bool auto) { }
}

public class GameController
{
    public class State { }
}

public static class GameGeneric
{
    public static T Make<T>(T x) => x;
}

public class GameBase { public float baseField; }
public class GameItem : GameBase { }

public static class Releases { public const int releaseNumber = 140; }

public static class GameAnon { public static object Make() => new { x = 1, y = 2 }; }
