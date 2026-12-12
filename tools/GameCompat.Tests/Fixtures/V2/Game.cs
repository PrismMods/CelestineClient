// A stand-in for a newer game build's code: adds addedLater, drops OnlyInV1.
public class GameTracker
{
    private float addedLater;
    public void AddHit(float angle) { addedLater += angle; }
    public void AddHit(float angle, bool auto) { }
}

public class GameController
{
    public class State { }
}
