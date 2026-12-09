#ifndef SIMPLEROUTINGTREE_H
#define SIMPLEROUTINGTREE_H


enum{
	//Q SIZES
	SENDER_QUEUE_SIZE=5,
	RECEIVER_QUEUE_SIZE=3,
	//MSG LENGTHS
	AM_SIMPLEROUTINGTREEMSG=22,
	AM_ROUTINGMSG=22,
	AM_NOTIFYPARENTMSG=12,
	//TIMER DURATIONS
	TIMER_FAST_PERIOD=200,//ms shaved off of each tree levels deadline (curfunc*TIMER_MULTIPLIER)
	TIMER_LEDS_MILLI=1000,
	MINIMUM_ROUND_DURATION=3,//equivalent to 30s
	MAXIMUM_ROUND_DURATION=10, //equivalent to 100s
	TIMER_MULTIPLIER=10000, //10 seconds
	MINIMUM_JITTER = 10, //ms added on the timer to avoid children sending overlapping messages
	MAXIMUM_JITTER = 30, //ms 
	PERCENTAGE = 10, //% of the total epoch makes the "grace period" to avoid overflowing into the next round
	SEED = 11, //seed to initialize random module
};
/*uint16_t AM_ROUTINGMSG=AM_SIMPLEROUTINGTREEMSG;
uint16_t AM_NOTIFYPARENTMSG=AM_SIMPLEROUTINGTREEMSG;
*/

//Oi entoles synathroishs pou mporei na steilei o stathmos vasis.
typedef enum{
	IDLE = 0, //Possibly unnecessary
	SUM = 1,
	AVRG = 2,
	VAR = 3,
	MAX = 4,

} AggregationFunc;

typedef nx_struct RoutingMsg
{
	nx_uint8_t depth;
	nx_uint8_t func; //H ekastote entolh. Panta ena byte ara den lamvanw ypopsin metablhto mhkos payload.
	nx_uint64_t deadline; //Multiply by 10000(ms) to get interval  
} RoutingMsg;

//Notify parent with variance results
typedef nx_struct NotifyParentMsg
{	
	nx_uint32_t sum; //SUM <= 6553500 (=65535*100 ) -> uint32_t
	nx_uint16_t count;// TinyOS mote limit is 65535 -> uint16_t
	nx_uint64_t sumsq;//SUM^2 -> uint64_t
} NotifyParentMsg;

//Notify parent with sum results
typedef nx_struct NotifyParentMsgSum
{
	nx_uint32_t sum; 
} NotifyParentMsgSum;

//Notify parent with average results
typedef nx_struct NotifyParentMsgAvrg
{
	nx_uint32_t sum;
	nx_uint16_t count; // TinyOS mote limit is 65535 -> uint16_t
} NotifyParentMsgAvrg;

//Notify parent with max results
typedef nx_struct NotifyParentMsgMax
{
	nx_uint8_t max; // 1..100 -> uint8_t
} NotifyParentMsgMax;

#endif
